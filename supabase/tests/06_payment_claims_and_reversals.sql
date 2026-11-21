-- Test Suite 06: Payment claims, verify, reject, reversal, references, immutability
BEGIN;

-- The helpers below (public._t_*) are created by this transaction and are called after SET ROLE anon/authenticated.
-- Since migration 20261121000001 new functions no longer get PUBLIC EXECUTE by default, so that default is lifted
-- for this rolled-back transaction only (ALTER DEFAULT PRIVILEGES is transactional).
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT EXECUTE ON FUNCTIONS TO PUBLIC;

-- Helper (rolled back with the transaction): run SQL as current role, expect an error
CREATE FUNCTION public._t_expect_error(p_sql text, p_pattern text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE p_pattern THEN
      RETURN;
    END IF;
    RAISE EXCEPTION 'Unexpected error for [%]: % (expected pattern %)', p_sql, SQLERRM, p_pattern;
  END;
  RAISE EXCEPTION 'Assertion Failed: no error for [%] (expected pattern %)', p_sql, p_pattern;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-cccc-4ccc-cccc-cccccccccccc';
  v_cycle text := public.current_cycle_id();
  v_pa uuid; v_pb uuid; v_pc uuid;
  v_ca uuid; v_cb uuid; v_cc uuid; v_vp uuid;
  v_res jsonb;
  v_status text;
  v_amount numeric;
  v_by uuid;
  v_n int;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- Profiles: A = 2 shares (500), B = 4 shares (1000), C = 2 shares (500)
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_pa := (public.register_donor_profile('Donor A', NULL, '+919876543201', 2, true)->>'profile_id')::uuid;

  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
  v_pb := (public.register_donor_profile('Donor B', NULL, '+919876543202', 4, true)->>'profile_id')::uuid;

  PERFORM set_config('request.jwt.claim.sub', v_c::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_c, 'role', 'authenticated')::text, true);
  v_pc := (public.register_donor_profile('Donor C', NULL, '+919876543203', 2, true)->>'profile_id')::uuid;

  -- Admin initializes the current cycle
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  -- 1. A submits a claim: amount comes from the snapshot
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  v_res := public.submit_payment_claim(v_pa, v_cycle, 'UPI', 'TXN123456789', NULL, 'test');
  IF (v_res->>'success')::boolean IS NOT TRUE OR (v_res->>'amount')::numeric <> 500.00 OR (v_res->>'shares')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: claim A wrong, got %', v_res;
  END IF;
  v_ca := (v_res->>'claim_id')::uuid;

  -- 2. Duplicate reference (case and whitespace normalised) rejected for another profile
  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);

  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pb, v_cycle, 'UPI', ' txn123 456789 '),
    '%already been used%');

  -- 3. Reference is optional
  v_res := public.submit_payment_claim(v_pb, v_cycle, 'UPI');
  IF (v_res->>'success')::boolean IS NOT TRUE OR (v_res->>'amount')::numeric <> 1000.00 THEN
    RAISE EXCEPTION 'Assertion Failed: claim B without reference wrong, got %', v_res;
  END IF;
  v_cb := (v_res->>'claim_id')::uuid;

  -- 4. Second active claim for same profile and cycle rejected
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pa, v_cycle, 'UPI', 'TXNOTHER0001'),
    '%already exists%');

  -- 5. Input validation and ownership (as C)
  PERFORM set_config('request.jwt.claim.sub', v_c::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_c, 'role', 'authenticated')::text, true);

  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pc, v_cycle, 'CRYPTO', 'TXNVALID0001'),
    '%Payment method is required and must be UPI.%');
  -- UPI only: a bank transfer claim is refused with a friendly message and creates nothing
  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pc, v_cycle, 'BANK_TRANSFER', 'TXNBANK0001'),
    '%Only UPI payments are accepted%');
  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pc, v_cycle, 'UPI', 'TX'),
    '%at least 4 characters%');
  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pa, v_cycle, 'UPI', 'TXNSTEAL0001'),
    '%Unauthorized%');

  -- 6. Donors cannot run admin actions
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_ca), '%Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, %L)', v_ca, 'Some valid reason'), '%Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, %L)', gen_random_uuid(), 'Some valid reason'), '%Unauthorized%');

  -- 7. Admin verifies A
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  v_res := public.verify_payment_claim(v_ca, 'Verified against bank statement');
  v_vp := (v_res->>'verified_payment_id')::uuid;

  PERFORM set_config('role', 'postgres', true);
  SELECT status INTO v_status FROM public.payment_claims WHERE id = v_ca;
  IF v_status <> 'VERIFIED' THEN
    RAISE EXCEPTION 'Assertion Failed: claim A status expected VERIFIED, got %', v_status;
  END IF;
  SELECT verified_amount, status, verified_by INTO v_amount, v_status, v_by
  FROM public.verified_payments WHERE id = v_vp;
  IF v_amount <> 500.00 OR v_status <> 'ACTIVE' OR v_by <> v_admin THEN
    RAISE EXCEPTION 'Assertion Failed: verified_payments row wrong (%, %, %).', v_amount, v_status, v_by;
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_ca), '%cannot be verified%');

  -- 8. Reject B: reason rules, then valid rejection, then not repeatable
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, %L)', v_cb, 'Bad'), '%at least 5 characters%');
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, %L)', v_cb, NULL::text), '%at least 5 characters%');

  PERFORM public.reject_payment_claim(v_cb, 'Transaction not found on bank statement');
  PERFORM set_config('role', 'postgres', true);
  SELECT status INTO v_status FROM public.payment_claims WHERE id = v_cb;
  IF v_status <> 'REJECTED' THEN
    RAISE EXCEPTION 'Assertion Failed: claim B status expected REJECTED, got %', v_status;
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, %L)', v_cb, 'Another valid reason'), '%cannot be rejected%');

  -- 9. Reference of a REJECTED claim can be used again
  PERFORM set_config('request.jwt.claim.sub', v_c::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_c, 'role', 'authenticated')::text, true);
  v_cc := (public.submit_payment_claim(v_pc, v_cycle, 'UPI', 'TXNREUSE0001')->>'claim_id')::uuid;

  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  PERFORM public.reject_payment_claim(v_cc, 'Reference does not match any payment');

  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
  v_res := public.submit_payment_claim(v_pb, v_cycle, 'UPI', 'TXNREUSE0001');
  IF (v_res->>'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: B resubmit after rejection failed, got %', v_res;
  END IF;

  -- 10. Reverse A's verified payment
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, %L)', v_vp, 'Bad'), '%at least 5 characters%');
  PERFORM public.reverse_verified_payment(v_vp, 'Bank chargeback confirmed by trust officer');

  PERFORM set_config('role', 'postgres', true);
  SELECT status INTO v_status FROM public.verified_payments WHERE id = v_vp;
  IF v_status <> 'REVERSED' THEN
    RAISE EXCEPTION 'Assertion Failed: verified payment expected REVERSED, got %', v_status;
  END IF;
  SELECT status INTO v_status FROM public.payment_claims WHERE id = v_ca;
  IF v_status <> 'REVERSED' THEN
    RAISE EXCEPTION 'Assertion Failed: claim A expected REVERSED, got %', v_status;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.payment_reversals WHERE verified_payment_id = v_vp) THEN
    RAISE EXCEPTION 'Assertion Failed: payment_reversals row missing.';
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, %L)', v_vp, 'Reverse again please'), '%already been reversed%');

  -- 11. After reversal A may pay again, but the old reference stays blocked
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  PERFORM public._t_expect_error(
    format('SELECT public.submit_payment_claim(%L, %L, %L, %L)', v_pa, v_cycle, 'UPI', 'TXN123456789'),
    '%already been used%');

  v_res := public.submit_payment_claim(v_pa, v_cycle, 'UPI', 'TXNNEWAFTERREV1');
  IF (v_res->>'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: A resubmit after reversal failed, got %', v_res;
  END IF;

  -- 12. Direct writes denied for donors
  PERFORM public._t_expect_error('INSERT INTO public.payment_claims (donor_profile_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.verified_payments SET status = ''ACTIVE''', '%permission denied%');

  -- 13. Append-only ledgers
  PERFORM set_config('role', 'postgres', true);
  PERFORM public._t_expect_error('UPDATE public.payment_reversals SET reason = ''tampered reason''', '%append-only%');
  PERFORM public._t_expect_error('DELETE FROM public.audit_logs', '%append-only%');

  -- 14. Audit trail written
  SELECT count(*) INTO v_n FROM public.audit_logs
  WHERE action IN ('SUBMIT_PAYMENT_CLAIM', 'VERIFY_PAYMENT_CLAIM', 'REJECT_PAYMENT_CLAIM', 'REVERSE_VERIFIED_PAYMENT');
  IF v_n < 6 THEN
    RAISE EXCEPTION 'Assertion Failed: expected at least 6 payment audit rows, got %', v_n;
  END IF;

  RAISE NOTICE 'Test Suite 06: Payment claim, verify, reject, reversal and reference checks PASSED.';
END;
$$;

ROLLBACK;