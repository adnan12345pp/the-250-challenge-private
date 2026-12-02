-- Test Suite 19: admin read RPCs of Stage 3 (admin_payment_queue, admin_cycle_overview, admin_profile_directory,
-- admin_claim_history) and the shared row source behind the queue and the overview.
BEGIN;

-- The helpers below (public._t_*) are created by this transaction and are called after SET ROLE anon/authenticated.
-- Since migration 20261121000001 new functions no longer get PUBLIC EXECUTE by default, so that default is lifted
-- for this rolled-back transaction only (ALTER DEFAULT PRIVILEGES is transactional).
ALTER DEFAULT PRIVILEGES FOR ROLE postgres GRANT EXECUTE ON FUNCTIONS TO PUBLIC;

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
    RAISE EXCEPTION 'Unexpected error for [%]: % (expected %)', left(p_sql, 120), SQLERRM, p_pattern;
  END;
  RAISE EXCEPTION 'Assertion Failed: no error for [%] (expected %)', left(p_sql, 120), p_pattern;
END;
$$;

CREATE FUNCTION public._t_expect_eq(p_sql text, p_expected text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  EXECUTE p_sql INTO v;
  IF v IS DISTINCT FROM p_expected THEN
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', left(p_sql, 200), p_expected, v;
  END IF;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1919-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1919-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1919-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-1919-4ccc-cccc-cccccccccccc';
  v_d uuid := 'dddddddd-1919-4ddd-dddd-dddddddddddd';
  v_cycle text := public.current_cycle_id();
  v_prev text := to_char(to_date(public.current_cycle_id() || '-01', 'YYYY-MM-DD') - interval '1 month', 'YYYY-MM');
  v_p1 uuid; v_p2 uuid; v_p3 uuid; v_p4 uuid; v_p5 uuid; v_p6 uuid; v_p7 uuid;
  v_c1 uuid; v_c2 uuid; v_c3 uuid; v_c4 uuid; v_c5 uuid; v_c7 uuid;
  v_vp7 uuid;
  v_ref1 text;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin19@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a19@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b19@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c19@alathariya.org', 'authenticated', 'authenticated'),
    (v_d, 'd19@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 19') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture: 7 profiles on 4 logins (A has two, C has two, D has two) =====
  PERFORM public._t_as(v_a);
  v_p1 := (public.register_donor_profile('Amina Khan', 'Mr Hameed', '+919876540001', 2, true)->>'profile_id')::uuid;
  v_p5 := (public.register_donor_profile('Amina Junior', NULL, '+919876540001', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_p2 := (public.register_donor_profile('Bilal Ahmed', NULL, '+919876540002', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_c);
  v_p3 := (public.register_donor_profile('Chitra Nair', NULL, '+919876540003', 3, true)->>'profile_id')::uuid;
  v_p7 := (public.register_donor_profile('Farid Khan', NULL, '+919876540003', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_d);
  v_p4 := (public.register_donor_profile('Dawood Ali', NULL, '+919876540004', 1, true)->>'profile_id')::uuid;
  v_p6 := (public.register_donor_profile('Esha Menon', NULL, '+919876540004', 1, true)->>'profile_id')::uuid;

  -- ===== 0. Before the cycle is initialized: nothing to list, overview says so =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue()', '0');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''exists''', 'false');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''claims_open''', 'false');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''snapshots''', '0');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''pending_count''', '0');
  -- the cron block is always present; locally pg_cron may be absent (available false) or present: only the shape is fixed
  PERFORM public._t_expect_eq('SELECT (public.admin_cycle_overview()->''cron''->>''available'') IS NOT NULL', 'true');

  PERFORM public.initialize_cycle_commitments(v_cycle);

  -- ===== Claims =====
  PERFORM public._t_as(v_a);
  v_c1 := (public.submit_payment_claim(v_p1, v_cycle, 'UPI', '111111111111')->>'claim_id')::uuid;
  PERFORM public._t_as(v_b);
  v_c2 := (public.submit_payment_claim(v_p2, v_cycle, 'UPI', '222222222222')->>'claim_id')::uuid;
  PERFORM public._t_as(v_c);
  v_c3 := (public.submit_payment_claim(v_p3, v_cycle, 'UPI', '333333333333')->>'claim_id')::uuid;
  v_c7 := (public.submit_payment_claim(v_p7, v_cycle, 'UPI', '777777777777')->>'claim_id')::uuid;
  PERFORM public._t_as(v_d);
  v_c4 := (public.submit_payment_claim(v_p4, v_cycle, 'UPI', '444444444444')->>'claim_id')::uuid;

  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_c3, NULL);
  v_vp7 := (public.verify_payment_claim(v_c7, NULL)->>'verified_payment_id')::uuid;
  PERFORM public.reverse_verified_payment(v_vp7, 'Not found in statement');
  PERFORM public.reject_payment_claim(v_c4, 'Amount does not match');

  -- Same UTR as the rejected claim (allowed: a rejected claim frees its UTR)
  PERFORM public._t_as(v_a);
  v_c5 := (public.submit_payment_claim(v_p5, v_cycle, 'UPI', '444444444444')->>'claim_id')::uuid;

  -- Deactivated unpaid mid-month (effective now)
  PERFORM public._t_as(v_d);
  PERFORM public.deactivate_donor_profile(v_p6);

  -- Controlled claim times: P2 oldest, then P1, P5 newest (now)
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET created_at = now() - interval '3 hours' WHERE id = v_c2;
  UPDATE public.payment_claims SET created_at = now() - interval '1 hour' WHERE id = v_c1;
  SELECT payment_ref INTO v_ref1 FROM public.donor_profiles WHERE id = v_p1;

  -- ===== 1. Queue: counted profiles only by default, PENDING first (oldest first), then by name =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue()', '6');
  PERFORM public._t_expect_eq('SELECT max(total_count)::text FROM public.admin_payment_queue()', '6');
  PERFORM public._t_expect_eq(
    'SELECT string_agg(full_name, ''|'') FROM (SELECT full_name FROM public.admin_payment_queue()) s',
    'Bilal Ahmed|Amina Khan|Amina Junior|Chitra Nair|Dawood Ali|Farid Khan');

  -- status filters
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(''PENDING'')', '3');
  PERFORM public._t_expect_eq('SELECT string_agg(full_name, ''|'') FROM (SELECT full_name FROM public.admin_payment_queue(''VERIFIED'')) s', 'Chitra Nair');
  PERFORM public._t_expect_eq('SELECT string_agg(full_name, ''|'') FROM (SELECT full_name FROM public.admin_payment_queue(''REJECTED'')) s', 'Dawood Ali');
  -- UNPAID = NOT_PAID + REVERSED: the reversed one (Farid) is here, Esha (deactivated) is not
  PERFORM public._t_expect_eq('SELECT string_agg(full_name || ''/'' || payment_status, ''|'') FROM (SELECT full_name, payment_status FROM public.admin_payment_queue(''UNPAID'')) s', 'Farid Khan/REVERSED');

  -- known issue: the unpaid-deactivated profile is hidden by default and labelled when included
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, true)', '7');
  PERFORM public._t_expect_eq(
    'SELECT profile_status || ''/'' || payment_status FROM public.admin_payment_queue(NULL, ''esha'', true)', 'DEACTIVATED/NOT_PAID');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''esha'')', '0');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(''UNPAID'', NULL, true)', '2');

  -- row contents
  PERFORM public._t_expect_eq(
    format('SELECT phone_number || ''/'' || shares || ''/'' || expected_amount || ''/'' || reference_no || ''/'' || (claim_id = %L)::text FROM public.admin_payment_queue(NULL, ''amina khan'')', v_c1),
    '+919876540001/2/500.00/111111111111/true');
  PERFORM public._t_expect_eq(
    format('SELECT (verified_payment_id IS NOT NULL)::text || ''/'' || claimed_amount FROM public.admin_payment_queue(''VERIFIED'')'), 'true/750.00');
  -- a reversed claim has no active verified payment but keeps its claim id
  PERFORM public._t_expect_eq(
    format('SELECT (verified_payment_id IS NULL)::text || ''/'' || (claim_id = %L)::text FROM public.admin_payment_queue(''UNPAID'')', v_c7), 'true/true');

  -- duplicate UTR information: P4 (rejected) and P5 (pending) share a UTR, P1 does not
  PERFORM public._t_expect_eq('SELECT utr_other_claims::text FROM public.admin_payment_queue(NULL, ''amina junior'')', '1');
  PERFORM public._t_expect_eq('SELECT utr_other_claims::text FROM public.admin_payment_queue(NULL, ''dawood'')', '1');
  PERFORM public._t_expect_eq('SELECT utr_other_claims::text FROM public.admin_payment_queue(NULL, ''amina khan'')', '0');

  -- search by name, C/o, phone, UTR and payment_ref (hint), literal (no wildcards)
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''BILAL'')', '1');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''hameed'')', '1');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''9876540003'')', '2');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''333333'')', '1');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_payment_queue(NULL, %L)', lower(v_ref1)), '1');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''%'')', '0');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''   '')', '6');

  -- paging with total_count
  PERFORM public._t_expect_eq('SELECT count(*)::text || ''/'' || max(total_count) FROM public.admin_payment_queue(NULL, NULL, false, 2, 0)', '2/6');
  PERFORM public._t_expect_eq('SELECT count(*)::text || ''/'' || max(total_count) FROM public.admin_payment_queue(NULL, NULL, false, 2, 4)', '2/6');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, false, 2, 10)', '0');

  -- input checks
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(''BOGUS'')', '%Invalid status filter%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 0, 0)', '%Limit must be between 1 and 200%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 201, 0)', '%Limit must be between 1 and 200%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, NULL, 0)', '%Limit must be between 1 and 200%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 25, -1)', '%Offset must be 0 or greater%');

  -- ===== 2. Overview: totals agree with the queue =====
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''exists''', 'true');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''initialization_status''', 'INITIALIZED');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''claims_open''', 'true');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''is_current''', 'true');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''initialized_by''', 'admin');
  PERFORM public._t_expect_eq('SELECT (public.admin_cycle_overview()->''cycle''->>''initialized_at'') IS NOT NULL', 'true');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''cycle''->>''snapshots''', '7');
  -- expected: 500 + 250 + 750 + 250 + 250 + 250 = 2250 (Esha, deactivated unpaid, is not counted)
  PERFORM public._t_expect_eq('SELECT (public.admin_cycle_overview()->''totals''->>''expected_amount'')::numeric::text', '2250.00');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''participants''', '6');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''shares''', '9');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''hidden_deactivated''', '1');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''pending_count''', '3');
  PERFORM public._t_expect_eq('SELECT (public.admin_cycle_overview()->''totals''->>''pending_amount'')::numeric::text', '1000.00');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''verified_count''', '1');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''rejected_count''', '1');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''unpaid_count''', '1');
  PERFORM public._t_expect_eq('SELECT (public.admin_cycle_overview()->''totals''->>''unpaid_amount'')::numeric::text', '250.00');
  -- collected = active verified payments only (Chitra 750; Farid's was reversed)
  PERFORM public._t_expect_eq('SELECT (public.admin_cycle_overview()->''totals''->>''collected_amount'')::numeric::text', '750.00');
  -- the tab counts equal what the queue lists
  PERFORM public._t_expect_eq(
    'SELECT ((public.admin_cycle_overview()->''totals''->>''pending_count'')::int = (SELECT count(*) FROM public.admin_payment_queue(''PENDING'')))::text', 'true');
  PERFORM public._t_expect_eq(
    'SELECT ((public.admin_cycle_overview()->''totals''->>''unpaid_count'')::int = (SELECT count(*) FROM public.admin_payment_queue(''UNPAID'')))::text', 'true');
  -- another cycle that does not exist: says so, zero totals
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview(''2020-01'')->''cycle''->>''exists''', 'false');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview(''2020-01'')->''cycle''->>''is_current''', 'false');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview(''2020-01'')->''totals''->>''participants''', '0');
  PERFORM public._t_expect_error('SELECT public.admin_cycle_overview(''2020-13'')', '%Invalid cycle ID format%');

  -- ===== 3. Directory =====
  PERFORM public._t_expect_eq('SELECT count(*)::text || ''/'' || max(total_count) FROM public.admin_profile_directory()', '7/7');
  PERFORM public._t_expect_eq(
    'SELECT string_agg(full_name || ''/'' || login_profile_count || ''/'' || has_login::text, ''|'') FROM (SELECT full_name, login_profile_count, has_login FROM public.admin_profile_directory(''9876540001'')) s',
    'Amina Junior/2/true|Amina Khan/2/true');
  PERFORM public._t_expect_eq('SELECT string_agg(full_name, ''|'') FROM (SELECT full_name FROM public.admin_profile_directory(NULL, ''DEACTIVATED'')) s', 'Esha Menon');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_profile_directory(NULL, ''ACTIVE'')', '6');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_profile_directory(%L)', lower(v_ref1)), '1');
  PERFORM public._t_expect_eq('SELECT shares::text || ''/'' || COALESCE(next_shares::text, ''none'') FROM public.admin_profile_directory(''hameed'')', '2/none');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_profile_directory(''%'')', '0');
  PERFORM public._t_expect_eq('SELECT count(*)::text || ''/'' || max(total_count) FROM public.admin_profile_directory(NULL, NULL, 3, 6)', '1/7');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_profile_directory(NULL, ''PAUSED'')', '%Invalid status filter%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_profile_directory(NULL, NULL, 0, 0)', '%Limit must be between 1 and 200%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_profile_directory(NULL, NULL, 25, -5)', '%Offset must be 0 or greater%');

  -- ===== 4. Claim history =====
  PERFORM public._t_expect_eq('SELECT count(*)::text || ''/'' || max(total_count) FROM public.admin_claim_history()', '6/6');
  PERFORM public._t_expect_eq(
    format('SELECT status || ''/'' || (verified_payment_id IS NOT NULL)::text FROM public.admin_claim_history(%L)', v_p3), 'VERIFIED/true');
  PERFORM public._t_expect_eq(
    'SELECT status || ''/'' || (verified_payment_id IS NULL)::text || ''/'' || reversal_reason FROM public.admin_claim_history(NULL, NULL, ''REVERSED'')',
    'REVERSED/true/Not found in statement');
  PERFORM public._t_expect_eq('SELECT full_name FROM public.admin_claim_history(NULL, NULL, ''REJECTED'')', 'Dawood Ali');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_claim_history(NULL, NULL, ''PENDING'')', '3');
  -- the shared UTR is found on both claims (the rejected one and the pending one)
  PERFORM public._t_expect_eq(
    'SELECT string_agg(status, ''|'') FROM (SELECT status FROM public.admin_claim_history(NULL, NULL, NULL, ''444444444444'') ORDER BY status) s', 'PENDING|REJECTED');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_claim_history(NULL, NULL, NULL, %L)', lower(v_ref1)), '1');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_claim_history(NULL, %L)', v_cycle), '6');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_claim_history(NULL, ''2020-01'')', '0');
  -- newest first: P5 was submitted last of the untouched times (created at now), P2 is the oldest
  PERFORM public._t_expect_eq('SELECT full_name FROM public.admin_claim_history(NULL, NULL, NULL, NULL, 1, 5)', 'Bilal Ahmed');
  PERFORM public._t_expect_eq('SELECT max(total_count)::text FROM public.admin_claim_history(NULL, NULL, NULL, NULL, 2, 0)', '6');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history(NULL, ''2026-99'')', '%Invalid cycle ID format%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history(NULL, NULL, ''NOT_PAID'')', '%Invalid status filter%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history(NULL, NULL, NULL, NULL, 201, 0)', '%Limit must be between 1 and 200%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history(NULL, NULL, NULL, NULL, 25, -1)', '%Offset must be 0 or greater%');

  -- ===== 5. Access: admin only, never anon, never a donor; service_role is allowed =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue()', '%permission denied%');
  PERFORM public._t_expect_error('SELECT public.admin_cycle_overview()', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_profile_directory()', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history()', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public._admin_cycle_rows(''2026-11'')', '%permission denied%');

  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT public.admin_cycle_overview()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_profile_directory()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public._admin_cycle_rows(''2026-11'')', '%permission denied%');

  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue()', '6');
  PERFORM public._t_expect_eq('SELECT public.admin_cycle_overview()->''totals''->>''participants''', '6');
  PERFORM public._t_expect_eq('SELECT max(total_count)::text FROM public.admin_profile_directory()', '7');
  PERFORM public._t_expect_eq('SELECT max(total_count)::text FROM public.admin_claim_history()', '6');

  -- ===== 6. The queue of an EARLIER month (p_cycle_id, migration 20261202000001) =====
  -- Fixture: last month as it looks after the roll (initialized, no longer active), with snapshots of three profiles
  -- and two claims: P1 still PENDING, P2 REJECTED, P6 (deactivated since, unpaid) no claim.
  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.campaign_cycles (id, cycle_label, start_date, end_date, due_date, initialization_status, is_active)
  VALUES (v_prev, 'Previous test cycle', to_date(v_prev || '-01', 'YYYY-MM-DD'),
          (to_date(v_prev || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date,
          (to_date(v_prev || '-01', 'YYYY-MM-DD') + interval '9 days')::date, 'INITIALIZED', false);
  INSERT INTO public.cycle_commitments (cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount)
  SELECT v_prev, c.donor_profile_id, c.id, c.shares_count, (c.shares_count * 250.00)::numeric(12,2)
  FROM public.commitments c WHERE c.donor_profile_id IN (v_p1, v_p2, v_p6);
  INSERT INTO public.payment_claims (donor_profile_id, cycle_id, commitment_id, claimed_amount, shares_covered, payment_method, reference_no, status, rejection_reason)
  SELECT c.donor_profile_id, v_prev, c.id, (c.shares_count * 250.00), c.shares_count, 'UPI',
         CASE WHEN c.donor_profile_id = v_p1 THEN 'PREV00000001' ELSE 'PREV00000002' END,
         CASE WHEN c.donor_profile_id = v_p1 THEN 'PENDING' ELSE 'REJECTED' END,
         CASE WHEN c.donor_profile_id = v_p1 THEN NULL ELSE 'Amount does not match' END
  FROM public.commitments c WHERE c.donor_profile_id IN (v_p1, v_p2);

  PERFORM public._t_as(v_admin);
  -- null, blank and the current month's own id all mean the current month, which is unaffected
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, NULL)', '6');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, ''  '')', '6');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L)', v_cycle), '6');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(''PENDING'')', '3');
  -- the earlier month lists only that month's rows, with that month's claim and status
  PERFORM public._t_expect_eq(
    format('SELECT string_agg(full_name || ''/'' || payment_status || ''/'' || COALESCE(reference_no, ''-''), ''|'') FROM (SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L)) s', v_prev),
    'Amina Khan/PENDING/PREV00000001|Bilal Ahmed/REJECTED/PREV00000002');
  PERFORM public._t_expect_eq(format('SELECT max(total_count)::text FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L)', v_prev), '2');
  PERFORM public._t_expect_eq(format('SELECT string_agg(full_name, ''|'') FROM (SELECT full_name FROM public.admin_payment_queue(''PENDING'', NULL, false, 25, 0, %L)) s', v_prev), 'Amina Khan');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''amina khan'', false, 25, 0, %L)', v_prev), '1');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''111111111111'', false, 25, 0, %L)', v_prev), '0');
  -- "include deactivated" keeps today's rule (today's state of the profile)
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, true, 25, 0, %L)', v_prev), '3');
  -- the tab counts of that month (admin_cycle_overview) agree with the queue
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''totals''->>''pending_count''', v_prev), '1');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''totals''->>''rejected_count''', v_prev), '1');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''totals''->>''participants''', v_prev), '2');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''cycle''->>''is_current''', v_prev), 'false');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''cycle''->>''claims_open''', v_prev), 'false');
  -- a month with no cycle lists nothing; a bad month is refused
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, ''2020-01'')', '0');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, ''2026-13'')', '%Invalid cycle ID format%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, ''november'')', '%Invalid cycle ID format%');
  -- the earlier month is no less protected
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L)', v_prev), '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT * FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L)', v_prev), 'Unauthorized%');
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L)', v_prev), '2');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 19: admin read RPCs (queue, overview, directory, history) PASSED.'; END $$;
