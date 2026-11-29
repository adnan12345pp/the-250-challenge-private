-- Test Suite 10: boundary and NULL checks for the current RPCs
BEGIN;

-- The helpers below (public._t_*) are created by this transaction and are called after SET ROLE anon/authenticated.
-- Since migration 20261121000001 new functions no longer get PUBLIC EXECUTE by default, so that default is lifted
-- for this rolled-back transaction only (ALTER DEFAULT PRIVILEGES is transactional).
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT EXECUTE ON FUNCTIONS TO PUBLIC;

-- Transaction-local helpers (rolled back at the end)
CREATE FUNCTION public._t_as(p_uid uuid, p_role text DEFAULT 'authenticated')
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('role', p_role, true);
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid::text, ''), true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', p_role)::text, true);
END;
$$;

CREATE FUNCTION public._t_expect_error(p_sql text, p_pattern text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE p_pattern THEN RETURN; END IF;
    RAISE EXCEPTION 'Unexpected error for [%]: % (expected %)', p_sql, SQLERRM, p_pattern;
  END;
  RAISE EXCEPTION 'Assertion Failed: no error for [%] (expected %)', p_sql, p_pattern;
END;
$$;

CREATE FUNCTION public._t_expect_count(p_sql text, p_expected int)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_n int;
BEGIN
  EXECUTE 'SELECT count(*) FROM (' || p_sql || ') q' INTO v_n;
  IF v_n <> p_expected THEN
    RAISE EXCEPTION 'Assertion Failed: [%] expected % rows, got %', p_sql, p_expected, v_n;
  END IF;
END;
$$;

CREATE FUNCTION public._t_expect_eq(p_sql text, p_expected text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  EXECUTE p_sql INTO v;
  IF v IS DISTINCT FROM p_expected THEN
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', p_sql, p_expected, v;
  END IF;
END;
$$;

-- Typed wrapper so NULL arguments resolve cleanly in dynamic SQL
CREATE FUNCTION public._t_reg(p_name text, p_phone text, p_shares int, p_accept boolean)
RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.register_donor_profile(p_name, NULL, p_phone, p_shares, p_accept);
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1010-4aaa-aaaa-aaaaaaaaaaaa';
  v_cycle text := public.current_cycle_id();
  v_next text := public.next_cycle_id();
  v_p4000 uuid; v_p_name2 uuid; v_p_plus uuid; v_p_ten uuid; v_p_fifteen uuid; v_cl uuid; v_pmax uuid;
  v_c1 uuid; v_c2 uuid; v_c3 uuid; v_c4 uuid; v_vp3 uuid; v_vp4 uuid;
  v_r record;
  v_msg text;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a10@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  INSERT INTO public.payment_instructions (key, bank_account_name, bank_account_no, bank_ifsc, upi_id, upi_qr_url)
  VALUES ('main_campaign', 'Test Placeholder', '0000001234567890', 'SBIN0001234', 'placeholder@upi', 'https://placehold.co/300x300/png')
  ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- =========================================================================
  -- 1. register_donor_profile boundaries
  -- =========================================================================
  PERFORM public._t_as(v_a);

  -- name
  PERFORM public._t_expect_error('SELECT public._t_reg(NULL, NULL, 1, true)', '%Name must be at least 2 characters%');
  PERFORM public._t_expect_error('SELECT public._t_reg(''A'', NULL, 1, true)', '%Name must be at least 2 characters%');
  PERFORM public._t_expect_error('SELECT public._t_reg('' A '', NULL, 1, true)', '%Name must be at least 2 characters%');
  -- shares
  PERFORM public._t_expect_error('SELECT public._t_reg(''Zero Shares'', NULL, 0, true)', '%Shares count must be between 1 and 4,000%');
  PERFORM public._t_expect_error('SELECT public._t_reg(''Too Many'', NULL, 4001, true)', '%Shares count must be between 1 and 4,000%');
  PERFORM public._t_expect_error('SELECT public._t_reg(''Null Shares'', NULL, NULL, true)', '%Shares count must be between 1 and 4,000%');
  -- commitment flag
  PERFORM public._t_expect_error('SELECT public._t_reg(''No Accept'', NULL, 1, false)', '%You must accept the monthly commitment%');
  PERFORM public._t_expect_error('SELECT public._t_reg(''Null Accept'', NULL, 1, NULL)', '%You must accept the monthly commitment%');
  -- phone
  PERFORM public._t_expect_error('SELECT public._t_reg(''Phone Nine'', ''987654321'', 1, true)', '%Invalid phone number format%');
  PERFORM public._t_expect_error('SELECT public._t_reg(''Phone Sixteen'', ''1234567890123456'', 1, true)', '%Invalid phone number format%');

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_a), 0);

  -- Accepted: 4000 shares on an empty campaign, then free the capacity again
  PERFORM public._t_as(v_a);
  v_p4000 := (public._t_reg('Max Shares Donor', NULL, 4000, true)->>'profile_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '4000');
  PERFORM public._t_as(v_a);
  PERFORM public.deactivate_donor_profile(v_p4000);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '0');

  -- Accepted: 2-char name + 1 share + NULL phone; '+91' phone; 10-digit and 15-digit phones
  PERFORM public._t_as(v_a);
  v_p_name2 := (public._t_reg('Ab', NULL, 1, true)->>'profile_id')::uuid;
  v_p_plus := (public._t_reg('Phone Plus', '+919876543210', 1, true)->>'profile_id')::uuid;
  v_p_ten := (public._t_reg('Phone Ten', '9876543211', 1, true)->>'profile_id')::uuid;
  v_p_fifteen := (public._t_reg('Phone Fifteen', '123456789012345', 1, true)->>'profile_id')::uuid;
  v_cl := (public._t_reg('Edge Claimant', '+919876543299', 2, true)->>'profile_id')::uuid;

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_a), 6);
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '6');

  -- =========================================================================
  -- 2. update_donor_profile is ADMIN ONLY: owner and anon are refused, boundaries run as the admin
  -- =========================================================================
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_cl, 'Edge Claimant', '+919999999999'), 'Unauthorized: Administrative privileges required.');
  PERFORM public._t_expect_eq(format('SELECT phone_number FROM public.donor_profiles WHERE id = %L', v_cl), '+919876543299');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_cl, 'Edge Claimant', '+919999999999'), '%permission denied%');
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_cl, 'A', '+919876543299'), '%Full name must be at least 2 characters%');
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_cl, ' A ', '+919876543299'), '%Full name must be at least 2 characters%');
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_cl, 'Edge Claimant', '987654321'), '%Invalid phone number format%');
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_cl, 'Edge Claimant', '1234567890123456'), '%Invalid phone number format%');

  -- two-character name accepted ('Cd', not 'Ab': another profile of this login is already 'Ab' with no C/o, and since
  -- migration 20261129000001 the same name and C/o twice on one login hits the unique person index)
  PERFORM public.update_donor_profile(v_cl, 'Cd', '+919876543210');
  PERFORM public._t_expect_eq(format('SELECT full_name FROM public.donor_profiles WHERE id = %L', v_cl), 'Cd');
  PERFORM public.update_donor_profile(v_cl, 'Edge Claimant', '9876543212');
  PERFORM public._t_expect_eq(format('SELECT phone_number FROM public.donor_profiles WHERE id = %L', v_cl), '9876543212');
  PERFORM public.update_donor_profile(v_cl, 'Edge Claimant', '123456789012345');
  PERFORM public._t_expect_eq(format('SELECT phone_number FROM public.donor_profiles WHERE id = %L', v_cl), '123456789012345');

  -- Observed behaviour: NULL phone is accepted (phone is optional, same as register)
  PERFORM public.update_donor_profile(v_cl, 'Edge Claimant', NULL);
  PERFORM public._t_expect_eq(format('SELECT (phone_number IS NULL)::text FROM public.donor_profiles WHERE id = %L', v_cl), 'true');

  -- Observed behaviour: NULL name is rejected (reported below, not asserted on the message)
  v_msg := NULL;
  BEGIN
    PERFORM public.update_donor_profile(v_cl, NULL, '+919876543299');
  EXCEPTION WHEN OTHERS THEN
    v_msg := SQLERRM;
  END;
  IF v_msg IS NULL THEN
    RAISE EXCEPTION 'Assertion Failed: update_donor_profile accepted a NULL name.';
  END IF;
  RAISE NOTICE 'Observed: update_donor_profile(NULL name) is rejected with: %', v_msg;

  PERFORM public.update_donor_profile(v_cl, 'Edge Claimant', '+919876543299');

  -- =========================================================================
  -- 3. initialize_cycle_commitments input validation, then real init
  -- =========================================================================
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error('SELECT public.initialize_cycle_commitments(NULL)', '%Invalid cycle ID format%');
  PERFORM public._t_expect_error('SELECT public.initialize_cycle_commitments(''2026-13'')', '%Invalid cycle ID format%');
  PERFORM public._t_expect_error('SELECT public.initialize_cycle_commitments(''2026-00'')', '%Invalid cycle ID format%');
  PERFORM public._t_expect_error('SELECT public.initialize_cycle_commitments(''abcd-ef'')', '%Invalid cycle ID format%');
  PERFORM public._t_expect_error(format('SELECT public.initialize_cycle_commitments(%L)', v_next), '%Only the current cycle%');

  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.cycle_commitments WHERE cycle_id = %L', v_cycle), 5);
  PERFORM public._t_expect_eq(format('SELECT sum(committed_shares)::text FROM public.cycle_commitments WHERE cycle_id = %L', v_cycle), '6');
  -- Rounding: 1 share = 250.00, 2 shares = 500.00
  PERFORM public._t_expect_eq(format('SELECT expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_p_name2), '250.00');
  PERFORM public._t_expect_eq(format('SELECT expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_cl), '500.00');

  -- =========================================================================
  -- 4. submit_payment_claim input validation (claimant, 2 shares)
  -- =========================================================================
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(NULL, %L, %L)', v_cycle, 'UPI'), '%Donor profile ID is required%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, NULL, %L)', v_cl, 'UPI'), '%Cycle ID is required%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, %L)', v_cl, v_cycle, 'upi'), '%Payment method is required%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, NULL)', v_cl, v_cycle), '%Payment method is required%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_cl, v_cycle, 'UPI', 'ABC'), '%at least 4 characters%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_cl, v_cycle, 'UPI', repeat('A', 101)), '%exceeds 100 characters%');

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.payment_claims WHERE donor_profile_id = %L', v_cl), 0);

  -- Empty reference is treated as NULL
  PERFORM public._t_as(v_a);
  v_c1 := (public.submit_payment_claim(v_cl, v_cycle, 'UPI', '')->>'claim_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT (reference_no IS NULL)::text FROM public.payment_claims WHERE id = %L', v_c1), 'true');

  -- =========================================================================
  -- 5a. reject_payment_claim reason boundaries (c1 PENDING)
  -- =========================================================================
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, NULL)', v_c1), '%Rejection reason is required%');
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, %L)', v_c1, 'abcd'), '%Rejection reason is required%');
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, %L)', v_c1, repeat('r', 1001)), '%exceeds maximum%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_c1), 'PENDING');

  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_c1, 'abcde');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_c1), 'REJECTED');

  -- 4-character reference accepted; reject with a 1000-character reason
  PERFORM public._t_as(v_a);
  v_c2 := (public.submit_payment_claim(v_cl, v_cycle, 'UPI', 'ABCD')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_c2, repeat('r', 1000));
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_c2), 'REJECTED');

  -- =========================================================================
  -- 5b. verify (NULL notes OK) and reverse_verified_payment reason boundaries
  -- =========================================================================
  -- 100-character reference accepted
  PERFORM public._t_as(v_a);
  v_c3 := (public.submit_payment_claim(v_cl, v_cycle, 'UPI', repeat('B', 100))->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  v_vp3 := (public.verify_payment_claim(v_c3, NULL)->>'verified_payment_id')::uuid;

  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, NULL)', v_vp3), '%Reversal reason is required%');
  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, %L)', v_vp3, 'abcd'), '%Reversal reason is required%');
  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, %L)', v_vp3, repeat('r', 1001)), '%exceeds maximum%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.verified_payments WHERE id = %L', v_vp3), 'ACTIVE');

  PERFORM public._t_as(v_admin);
  PERFORM public.reverse_verified_payment(v_vp3, 'abcde');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.verified_payments WHERE id = %L', v_vp3), 'REVERSED');

  PERFORM public._t_as(v_a);
  v_c4 := (public.submit_payment_claim(v_cl, v_cycle, 'UPI', 'WXYZ0004')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  v_vp4 := (public.verify_payment_claim(v_c4, 'second payment')->>'verified_payment_id')::uuid;
  PERFORM public.reverse_verified_payment(v_vp4, repeat('r', 1000));
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.verified_payments WHERE id = %L', v_vp4), 'REVERSED');

  -- =========================================================================
  -- 6. Guest UPI info and payment instructions
  -- =========================================================================
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_count('SELECT 1 FROM public.get_guest_upi_info()', 1);
  PERFORM public._t_expect_eq('SELECT (length(upi_id) > 0)::text FROM public.get_guest_upi_info()', 'true');
  PERFORM public._t_expect_error('SELECT * FROM public.get_payment_instructions()', '%permission denied%');

  -- =========================================================================
  -- 7. Rounding at the top end: 4000 shares = 1000000.00
  --    Snapshots are insert-only, so free the capacity (unpaid deactivation is immediate)
  --    and register a 4000-share profile after the cycle is initialized.
  -- =========================================================================
  PERFORM public._t_as(v_a);
  FOR v_r IN SELECT id FROM public.donor_profiles WHERE account_id = v_a AND is_active = true LOOP
    PERFORM public.deactivate_donor_profile(v_r.id);
  END LOOP;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '0');

  PERFORM public._t_as(v_a);
  v_pmax := (public._t_reg('Rounding Max', NULL, 4000, true)->>'profile_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_pmax), '1000000.00');
  PERFORM public._t_expect_eq(format('SELECT committed_shares::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_pmax), '4000');

  RAISE NOTICE 'Test Suite 10: boundary and NULL checks PASSED.';
END;
$$;

ROLLBACK;
