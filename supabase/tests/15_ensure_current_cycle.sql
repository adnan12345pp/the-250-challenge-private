-- Test Suite 15: ensure_current_cycle (automatic cycle initialization), the shared init core, and the claim-cycle helpers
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

DO $$
DECLARE
  v_admin uuid := '11111111-1515-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1515-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1515-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-1515-4ccc-cccc-cccccccccccc';
  v_d uuid := 'dddddddd-1515-4ddd-dddd-dddddddddddd';
  v_e uuid := 'eeeeeeee-1515-4eee-eeee-eeeeeeeeeeee';
  v_cycle text := public.current_cycle_id();
  v_next text := public.next_cycle_id();
  v_a1 uuid; v_a2 uuid; v_b1 uuid; v_c1 uuid; v_d1 uuid; v_e1 uuid;
  v_res jsonb;
  v_n int;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin15@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a15@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b15@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c15@alathariya.org', 'authenticated', 'authenticated'),
    (v_d, 'd15@alathariya.org', 'authenticated', 'authenticated'),
    (v_e, 'e15@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 15') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;
  INSERT INTO public.campaign_info (key) VALUES ('main_campaign') ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle) THEN
    RAISE EXCEPTION 'Precondition failed: the current cycle row already exists. Run supabase db reset first (and make sure no pg_cron job is scheduled locally).';
  END IF;

  -- ===== Fixture BEFORE the cycle exists =====
  PERFORM public._t_as(v_a);
  v_a1 := (public.register_donor_profile('Amina Khan', NULL, '+919876543211', 2, true)->>'profile_id')::uuid;
  v_a2 := (public.register_donor_profile('Zaid Khan', NULL, '+919876543212', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_b1 := (public.register_donor_profile('Bilal Ahmed', NULL, '+919876543213', 3, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_c);
  v_c1 := (public.register_donor_profile('Chand Pasha', NULL, '+919876543214', 4, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_d);
  v_d1 := (public.register_donor_profile('Dawood Sheikh', NULL, '+919876543215', 5, true)->>'profile_id')::uuid;

  -- b1: unpaid deactivation (effective now). c1: a queued share change. d1: a deactivation scheduled for this cycle.
  PERFORM public._t_as(v_b);
  PERFORM public.deactivate_donor_profile(v_b1);
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.commitments SET next_shares_count = 6 WHERE donor_profile_id = v_c1;
  UPDATE public.donor_profiles SET deactivated_from_cycle = v_cycle WHERE id = v_d1;

  -- Before the cycle exists nobody can pay
  PERFORM public._t_as(v_a);
  v_res := public.get_my_current_status(v_a1);
  IF (v_res->>'can_pay')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: can_pay must be false before the cycle exists: %', v_res;
  END IF;

  -- ===== Access: only service_role may call ensure_current_cycle; the internals are not callable at all =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public.ensure_current_cycle()', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public._initialize_cycle_core(%L, %L)', v_cycle, 'x'), '%permission denied%');
  PERFORM public._t_expect_error('SELECT public.claim_cycle_id()', '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT public.ensure_current_cycle()', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public._initialize_cycle_core(%L, %L)', v_cycle, 'x'), '%permission denied%');
  PERFORM public._t_expect_error('SELECT public.claim_cycle_id()', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.claim_cycle_is_open(%L)', v_cycle), '%permission denied%');
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error('SELECT public.ensure_current_cycle()', '%permission denied%');

  -- ===== First call (service_role, no JWT user, like pg_cron) creates the cycle and the snapshots =====
  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.ensure_current_cycle();
  IF (v_res->>'success')::boolean IS NOT TRUE OR v_res->>'cycle_id' <> v_cycle OR v_res ? 'already_initialized' THEN
    RAISE EXCEPTION 'Assertion Failed: first ensure_current_cycle result wrong: %', v_res;
  END IF;
  -- snapshots: a1, a2, c1 (b1 deactivated, d1 deactivated by schedule); shares 2 + 1 + 6 (queued change applied)
  IF (v_res->>'snapshots_created')::int <> 3 OR (v_res->>'total_shares')::int <> 9 THEN
    RAISE EXCEPTION 'Assertion Failed: expected 3 snapshots / 9 shares, got %', v_res;
  END IF;

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT initialization_status || '','' || is_active::text FROM public.campaign_cycles WHERE id = %L', v_cycle), 'INITIALIZED,true');
  PERFORM public._t_expect_eq(format('SELECT start_date = date_trunc(''month'', start_date)::date AND due_date = start_date + 9 FROM public.campaign_cycles WHERE id = %L', v_cycle), 'true');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.cycle_commitments WHERE cycle_id = %L', v_cycle), '3');
  PERFORM public._t_expect_eq(format('SELECT shares_count || ''/'' || COALESCE(next_shares_count::text, ''null'') FROM public.commitments WHERE donor_profile_id = %L', v_c1), '6/null');
  PERFORM public._t_expect_eq(format('SELECT is_active::text FROM public.donor_profiles WHERE id = %L', v_d1), 'false');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id IN (%L, %L)', v_cycle, v_b1, v_d1), '0');
  PERFORM public._t_expect_eq(
    format('SELECT (details->>''source'') || '','' || COALESCE(actor_id::text, ''no actor'') FROM public.audit_logs WHERE action = ''INITIALIZE_CYCLE'' AND target_id = %L', v_cycle),
    'ensure_current_cycle,no actor');

  -- ===== Second call is a no-op =====
  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.ensure_current_cycle();
  IF (v_res->>'already_initialized')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: second ensure_current_cycle should be already_initialized: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.cycle_commitments WHERE cycle_id = %L', v_cycle), '3');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.campaign_cycles', '1');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''INITIALIZE_CYCLE'' AND target_id = %L', v_cycle), '1');

  -- ===== The admin RPC still behaves exactly as before (shared core) =====
  PERFORM public._t_as(v_admin);
  v_res := public.initialize_cycle_commitments(v_cycle);
  IF (v_res->>'already_initialized')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: admin initialize on an initialized cycle should report already_initialized: %', v_res;
  END IF;
  PERFORM public._t_expect_error(format('SELECT public.initialize_cycle_commitments(%L)', v_next), 'Cannot initialize cycle%');
  PERFORM public._t_expect_error('SELECT public.initialize_cycle_commitments(''2026-13'')', 'Invalid cycle ID format%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.initialize_cycle_commitments(%L)', v_cycle), 'Unauthorized%');

  -- ===== Now people can pay =====
  PERFORM public._t_as(v_a);
  v_res := public.get_my_current_status(v_a1);
  IF (v_res->>'can_pay')::boolean IS NOT TRUE OR (v_res->>'expected_amount')::numeric <> 500 THEN
    RAISE EXCEPTION 'Assertion Failed: a1 should be able to pay 500: %', v_res;
  END IF;
  PERFORM public.submit_payment_claim(v_a1, v_cycle, 'UPI', '123456789015');

  -- ===== Mid-month registration: the new profile gets a snapshot at once (full amount) and can pay =====
  PERFORM public._t_as(v_e);
  v_e1 := (public.register_donor_profile('Esa Mohammed', NULL, '+919876543216', 2, true)->>'profile_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT committed_shares || ''/'' || expected_amount FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_e1), '2/500.00');
  PERFORM public._t_as(v_e);
  v_res := public.get_my_current_status(v_e1);
  IF (v_res->>'can_pay')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: mid-month registrant should be able to pay: %', v_res;
  END IF;

  -- ===== Unpaid-deactivated profile: cannot pay while inactive, reactivation mid-month gives it a snapshot =====
  PERFORM public._t_as(v_b);
  v_res := public.get_my_current_status(v_b1);
  IF (v_res->>'can_pay')::boolean IS NOT FALSE OR (v_res->>'is_active')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: deactivated profile must not be payable: %', v_res;
  END IF;
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, ''UPI'', NULL)', v_b1, v_cycle), '%Invalid, inactive, or unowned donor profile%');
  PERFORM public.reactivate_donor_profile(v_b1);
  v_res := public.get_my_current_status(v_b1);
  IF (v_res->>'can_pay')::boolean IS NOT TRUE OR (v_res->>'shares')::int <> 3 THEN
    RAISE EXCEPTION 'Assertion Failed: reactivated profile should owe this month (3 shares): %', v_res;
  END IF;

  -- ===== Claim-cycle helpers: the one place for the claim-cycle rule =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.claim_cycle_id() = public.current_cycle_id()', 'true');
  PERFORM public._t_expect_eq(format('SELECT public.claim_cycle_is_open(%L)::text', v_cycle), 'true');
  PERFORM public._t_expect_eq('SELECT public.claim_cycle_is_open(''2020-01'')::text', 'false');
  PERFORM public._t_expect_eq('SELECT COALESCE(public.claim_cycle_is_open(NULL)::text, ''null'')', 'false');
  PERFORM public._t_as(v_c);
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, ''2020-01'', ''UPI'', NULL)', v_c1), 'Cycle 2020-01 is not active or initialized for payments.');
  -- an initialized but no longer active cycle does not accept claims either
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.campaign_cycles SET is_active = false WHERE id = v_cycle;
  PERFORM public._t_expect_eq(format('SELECT public.claim_cycle_is_open(%L)::text', v_cycle), 'false');
  PERFORM public._t_as(v_c);
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, ''UPI'', NULL)', v_c1, v_cycle), 'Cycle % is not active or initialized for payments.');
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.campaign_cycles SET is_active = true WHERE id = v_cycle;

  -- ===== Month boundary is Asia/Kolkata, not UTC =====
  -- The real clock cannot be faked here, so the boundary is checked on the formula the functions use, plus a
  -- check that the functions are written with that formula.
  PERFORM public._t_expect_eq($q$SELECT to_char(timestamptz '2026-11-30 18:29:59+00' AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM')$q$, '2026-11');
  PERFORM public._t_expect_eq($q$SELECT to_char(timestamptz '2026-11-30 18:30:00+00' AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM')$q$, '2026-12');
  PERFORM public._t_expect_eq($q$SELECT to_char(timestamptz '2026-11-30 18:30:00+00' AT TIME ZONE 'UTC', 'YYYY-MM')$q$, '2026-11');
  PERFORM public._t_expect_eq($q$SELECT to_char(timestamptz '2026-12-31 18:30:00+00' AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM')$q$, '2027-01');
  PERFORM public._t_expect_eq($q$SELECT (pg_get_functiondef('public.current_cycle_id()'::regprocedure) LIKE '%Asia/Kolkata%')::text$q$, 'true');
  PERFORM public._t_expect_eq($q$SELECT (pg_get_functiondef('public.ensure_current_cycle()'::regprocedure) LIKE '%public.current_cycle_id()%')::text$q$, 'true');

  RAISE NOTICE 'Test Suite 15: ensure_current_cycle, shared init core and claim-cycle helper checks PASSED.';
END;
$$;

ROLLBACK;
