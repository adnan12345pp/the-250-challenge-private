-- Test Suite 08: RLS isolation (donor / anon / admin) and write lockdown
BEGIN;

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

CREATE FUNCTION public._t_try(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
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

CREATE FUNCTION public._t_expect_some(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_n int;
BEGIN
  EXECUTE 'SELECT count(*) FROM (' || p_sql || ') q' INTO v_n;
  IF v_n < 1 THEN
    RAISE EXCEPTION 'Assertion Failed: [%] expected at least 1 row, got 0', p_sql;
  END IF;
END;
$$;

-- Hidden = permission denied OR zero rows
CREATE FUNCTION public._t_expect_hidden(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_n int;
BEGIN
  BEGIN
    EXECUTE 'SELECT count(*) FROM (' || p_sql || ') q' INTO v_n;
  EXCEPTION WHEN insufficient_privilege THEN
    RETURN;
  END;
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'Assertion Failed: RLS breach, [%] returned % rows.', p_sql, v_n;
  END IF;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  v_cycle text := public.current_cycle_id();
  v_pa uuid; v_pb uuid; v_ca uuid; v_vp uuid;
  v_res jsonb;
  v_name text;
  v_is_admin boolean;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- ===== Data setup =====
  PERFORM public._t_as(v_a);
  v_pa := (public.register_donor_profile('Donor A', NULL, '+919876543201', 2, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_pb := (public.register_donor_profile('Donor B', NULL, '+919876543202', 2, true)->>'profile_id')::uuid;

  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(v_a);
  v_ca := (public.submit_payment_claim(v_pa, v_cycle, 'UPI', 'TXNRLS000001')->>'claim_id')::uuid;

  PERFORM public._t_as(v_admin);
  v_vp := (public.verify_payment_claim(v_ca)->>'verified_payment_id')::uuid;
  PERFORM public.reverse_verified_payment(v_vp, 'Reversal for RLS test data');

  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.reminder_logs (donor_profile_id, cycle_id, reminder_type, delivery_status)
  VALUES (v_pa, v_cycle, 'TEST', 'ACCEPTED_BY_SERVICE');

  PERFORM public._t_as(v_a);
  INSERT INTO public.push_subscriptions (account_id, endpoint, p256dh, auth_key)
  VALUES (v_a, 'https://push.example/a', 'k', 'a');

  -- ===== Donor B: sees only own profile/commitment, nothing else =====
  PERFORM public._t_as(v_b);

  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE id = %L', v_pa), 0);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE id = %L', v_pb), 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.commitments WHERE donor_profile_id = %L', v_pa), 0);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.commitments WHERE donor_profile_id = %L', v_pb), 1);

  PERFORM public._t_expect_hidden('SELECT 1 FROM public.cycle_commitments');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.verified_payments');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.payment_reversals');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.reminder_logs');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.audit_logs');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.admin_account');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.campaign_admin_settings');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.payment_instructions');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.cycle_initialization_logs');

  -- Public data and RPC-only data
  PERFORM public._t_expect_some('SELECT 1 FROM public.campaign_info');
  PERFORM public._t_expect_some('SELECT 1 FROM public.campaign_cycles');
  PERFORM public._t_expect_count('SELECT 1 FROM public.get_payment_instructions()', 1);

  -- Metadata role claims must not grant admin
  PERFORM set_config('request.jwt.claims', json_build_object(
    'sub', v_b, 'role', 'authenticated',
    'user_metadata', json_build_object('role', 'admin'),
    'app_metadata', json_build_object('role', 'admin'))::text, true);
  v_is_admin := public.is_admin();
  IF v_is_admin IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: metadata role claim granted admin.';
  END IF;
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_as(v_b);

  -- Direct writes denied
  PERFORM public._t_expect_error('INSERT INTO public.commitments (donor_profile_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.donor_profiles SET full_name = ''x''', '%permission denied%');
  PERFORM public._t_expect_error(format('INSERT INTO public.donor_profiles (account_id, full_name) VALUES (%L, %L)', v_b, 'Direct Insert'), '%permission denied%');
  PERFORM public._t_expect_error('DELETE FROM public.payment_claims', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.cycle_commitments (cycle_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.verified_payments (claim_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.payment_reversals (reason) VALUES (''x'')', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.audit_logs (action, target_type, target_id) VALUES (''x'', ''x'', ''x'')', '%permission denied%');
  PERFORM public._t_expect_error('DELETE FROM public.audit_logs', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.admin_account SET label = ''x''', '%permission denied%');

  -- RLS-filtered writes must change nothing
  PERFORM public._t_try('UPDATE public.campaign_info SET trust_name = ''Hacked''');
  PERFORM public._t_try('UPDATE public.campaign_admin_settings SET reminder_cooldown_hours = 1');
  PERFORM public._t_as(NULL, 'postgres');
  SELECT trust_name INTO v_name FROM public.campaign_info WHERE key = 'main_campaign';
  IF v_name = 'Hacked' THEN
    RAISE EXCEPTION 'Assertion Failed: donor modified campaign_info.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' AND reminder_cooldown_hours = 48) THEN
    RAISE EXCEPTION 'Assertion Failed: donor modified campaign_admin_settings.';
  END IF;

  -- ===== Push subscriptions: own only =====
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_hidden(format('SELECT 1 FROM public.push_subscriptions WHERE account_id = %L', v_a));
  PERFORM public._t_expect_error(
    format('INSERT INTO public.push_subscriptions (account_id, endpoint, p256dh, auth_key) VALUES (%L, %L, %L, %L)', v_a, 'https://push.example/x', 'k', 'a'),
    '%row-level security%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.push_subscriptions WHERE account_id = %L', v_a), 1);

  -- ===== Anonymous =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.donor_profiles');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.commitments');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.cycle_commitments');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.verified_payments');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.audit_logs');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.admin_account');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.campaign_admin_settings');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.payment_instructions');
  PERFORM public._t_expect_some('SELECT 1 FROM public.campaign_info');

  PERFORM public._t_expect_error('SELECT * FROM public.get_payment_instructions()', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.register_donor_profile(%L, %L, %L, %L, %L)', 'Anon', NULL::text, NULL::text, 1, true), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, %L)', v_pa, v_cycle, 'UPI'), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.deactivate_donor_profile(%L)', v_pa), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_pa), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_ca), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.initialize_cycle_commitments(%L)', v_cycle), '%permission denied%');

  -- ===== Admin sees everything =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE id IN (%L, %L)', v_pa, v_pb), 2);
  PERFORM public._t_expect_some('SELECT 1 FROM public.cycle_commitments');
  PERFORM public._t_expect_some('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_some('SELECT 1 FROM public.verified_payments');
  PERFORM public._t_expect_some('SELECT 1 FROM public.payment_reversals');
  PERFORM public._t_expect_some('SELECT 1 FROM public.reminder_logs');
  PERFORM public._t_expect_some('SELECT 1 FROM public.audit_logs');
  PERFORM public._t_expect_some('SELECT 1 FROM public.admin_account');
  PERFORM public._t_expect_some('SELECT 1 FROM public.campaign_admin_settings');

  RAISE NOTICE 'Test Suite 08: RLS isolation and write lockdown checks PASSED.';
END;
$$;

ROLLBACK;