-- Test Suite 24: acting on a claim of an EARLIER month changes that month only.
-- The admin can verify, reject, bulk verify, bulk reject and reverse last month's claims (the admin screen does so
-- through admin_payment_queue(p_cycle_id)). Whatever they do, this month stays exactly as it was: the donor's status
-- and "can pay", the commitments and snapshots, capacity, shares taken and paid, and this month's money. Everything
-- written carries last month's id. Last month is closed, so a donor cannot send a new claim for it.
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
  PERFORM set_config('request.jwt.claim.role', p_role, true);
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
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', left(p_sql, 200), p_expected, COALESCE(v, '<null>');
  END IF;
END;
$$;

-- Everything that belongs to THIS month (or to no month): read as service_role.
CREATE FUNCTION public._t_this_month(p_cycle text)
RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  RETURN jsonb_build_object(
    'commitments', (SELECT jsonb_agg(jsonb_build_array(donor_profile_id, shares_count, next_shares_count, status) ORDER BY donor_profile_id) FROM public.commitments),
    'snapshots', (SELECT jsonb_agg(jsonb_build_array(cycle_id, donor_profile_id, committed_shares, expected_amount) ORDER BY cycle_id, donor_profile_id) FROM public.cycle_commitments),
    'adjustments', (SELECT count(*) FROM public.cycle_share_adjustments),
    'profiles', (SELECT jsonb_agg(jsonb_build_array(id, is_active, deactivated_from_cycle) ORDER BY id) FROM public.donor_profiles),
    'cycles', (SELECT jsonb_agg(jsonb_build_array(id, initialization_status, is_active) ORDER BY id) FROM public.campaign_cycles),
    'claims', (SELECT jsonb_agg(jsonb_build_array(id, status) ORDER BY id) FROM public.payment_claims WHERE cycle_id = p_cycle),
    'verified', (SELECT jsonb_agg(jsonb_build_array(id, status, verified_amount) ORDER BY id) FROM public.verified_payments WHERE cycle_id = p_cycle),
    'public_stats', public.get_public_campaign_stats(),
    'overview', public.admin_cycle_overview(p_cycle) -> 'totals'
  );
END;
$$;

-- Fails, naming the part, if anything of this month differs from the picture taken before.
CREATE FUNCTION public._t_unchanged(p_label text, p_cycle text, p_before jsonb)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_now jsonb; v_key text;
BEGIN
  PERFORM public._t_as(NULL, 'service_role');
  v_now := public._t_this_month(p_cycle);
  FOR v_key IN SELECT jsonb_object_keys(p_before) LOOP
    IF v_now -> v_key IS DISTINCT FROM p_before -> v_key THEN
      RAISE EXCEPTION 'Assertion Failed (%): this month changed in "%": before %, after %', p_label, v_key, left((p_before -> v_key)::text, 300), left((v_now -> v_key)::text, 300);
    END IF;
  END LOOP;
END;
$$;

-- The donor's own view of this month, without the notice about earlier months (that one is meant to change)
CREATE FUNCTION public._t_view(p_profile uuid)
RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  RETURN (public.get_my_current_status(p_profile) - 'earlier_pending_cycle')::text;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-2424-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-2424-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-2424-4bbb-bbbb-bbbbbbbbbbbb';
  v_cycle text := public.current_cycle_id();
  v_prev text := to_char(to_date(public.current_cycle_id() || '-01', 'YYYY-MM-DD') - interval '1 month', 'YYYY-MM');
  v_label text;
  v_p1 uuid; v_p2 uuid; v_p3 uuid; v_p4 uuid; v_p5 uuid; v_p6 uuid;
  v_c1 uuid; v_c2 uuid; v_c3 uuid; v_c4 uuid; v_c5 uuid; v_c6 uuid;
  v_vp5 uuid;
  v_before jsonb;
  v_views_a text;
  v_views_b text;
BEGIN
  v_label := trim(to_char(to_date(v_prev || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin24@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a24@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b24@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 24') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture: six profiles; this month started; P6 has already paid this month =====
  PERFORM public._t_as(v_a);
  v_p1 := (public.register_donor_profile('Verify Case', NULL, '+919876552401', 2, true)->>'profile_id')::uuid;
  v_p2 := (public.register_donor_profile('Reject Case', NULL, '+919876552401', 1, true)->>'profile_id')::uuid;
  v_p5 := (public.register_donor_profile('Reverse Case', NULL, '+919876552401', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_p3 := (public.register_donor_profile('Bulk Verify Case', NULL, '+919876552402', 1, true)->>'profile_id')::uuid;
  v_p4 := (public.register_donor_profile('Bulk Reject Case', NULL, '+919876552402', 1, true)->>'profile_id')::uuid;
  v_p6 := (public.register_donor_profile('Bystander', NULL, '+919876552402', 3, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);
  PERFORM public._t_as(v_b);
  v_c6 := (public.submit_payment_claim(v_p6, v_cycle, 'UPI', '240000000006')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_c6, NULL);

  -- Last month as it looks after the roll: initialized, closed, with snapshots and five claims still PENDING
  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.campaign_cycles (id, cycle_label, start_date, end_date, due_date, initialization_status, is_active)
  VALUES (v_prev, 'Previous test cycle', to_date(v_prev || '-01', 'YYYY-MM-DD'),
          (to_date(v_prev || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date,
          (to_date(v_prev || '-01', 'YYYY-MM-DD') + interval '9 days')::date, 'INITIALIZED', false);
  INSERT INTO public.cycle_commitments (cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount)
  SELECT v_prev, c.donor_profile_id, c.id, c.shares_count, (c.shares_count * 250.00)::numeric(12,2)
  FROM public.commitments c;
  INSERT INTO public.payment_claims (donor_profile_id, cycle_id, commitment_id, claimed_amount, shares_covered, payment_method, reference_no, status)
  SELECT c.donor_profile_id, v_prev, c.id, (c.shares_count * 250.00), c.shares_count, 'UPI', 'PREV24-' || left(c.donor_profile_id::text, 8), 'PENDING'
  FROM public.commitments c WHERE c.donor_profile_id IN (v_p1, v_p2, v_p3, v_p4, v_p5);
  SELECT id INTO v_c1 FROM public.payment_claims WHERE donor_profile_id = v_p1 AND cycle_id = v_prev;
  SELECT id INTO v_c2 FROM public.payment_claims WHERE donor_profile_id = v_p2 AND cycle_id = v_prev;
  SELECT id INTO v_c3 FROM public.payment_claims WHERE donor_profile_id = v_p3 AND cycle_id = v_prev;
  SELECT id INTO v_c4 FROM public.payment_claims WHERE donor_profile_id = v_p4 AND cycle_id = v_prev;
  SELECT id INTO v_c5 FROM public.payment_claims WHERE donor_profile_id = v_p5 AND cycle_id = v_prev;

  -- The picture of this month before anything is done to last month
  PERFORM public._t_as(NULL, 'service_role');
  v_before := public._t_this_month(v_cycle);
  PERFORM public._t_expect_eq('SELECT public.get_public_campaign_stats()->>''shares_paid''', '3');
  PERFORM public._t_as(v_a);
  v_views_a := public._t_view(v_p1) || public._t_view(v_p2) || public._t_view(v_p5);
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''earlier_pending_cycle''', v_p1), v_prev);
  PERFORM public._t_as(v_b);
  v_views_b := public._t_view(v_p3) || public._t_view(v_p4) || public._t_view(v_p6);

  -- ===== Safeguards are the same for an earlier month =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_c1), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, ''Amount does not match'')', v_c1), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_verify_claims(ARRAY[%L]::uuid[])', v_c1), '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_c1), 'Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, ''Amount does not match'')', v_c1), 'Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_verify_claims(ARRAY[%L]::uuid[])', v_c1), 'Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_reject_claims(ARRAY[%L]::uuid[], ''Amount does not match'')', v_c1), 'Unauthorized%');
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public.reject_payment_claim(%L, ''no'')', v_c2), '%at least 5 characters%');
  PERFORM public._t_expect_eq(format('SELECT (public.bulk_reject_claims(ARRAY[%L]::uuid[], ''no'')->>''succeeded'')', v_c4), '0');

  -- ===== 1. Verify one claim of last month =====
  PERFORM public.verify_payment_claim(v_c1, NULL);
  PERFORM public._t_unchanged('verify', v_cycle, v_before);
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_c1), '%cannot be verified because status is VERIFIED%');

  -- ===== 2. Reject one =====
  PERFORM public.reject_payment_claim(v_c2, 'Amount does not match');
  PERFORM public._t_unchanged('reject', v_cycle, v_before);

  -- ===== 3. Bulk verify (one claim already handled is skipped) =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(
    format('SELECT (r->>''succeeded'') || ''/'' || (r->>''skipped'') FROM public.bulk_verify_claims(ARRAY[%L, %L]::uuid[]) r', v_c3, v_c1), '1/1');
  PERFORM public._t_unchanged('bulk verify', v_cycle, v_before);

  -- ===== 4. Bulk reject =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(
    format('SELECT (r->>''succeeded'') || ''/'' || (r->>''skipped'') FROM public.bulk_reject_claims(ARRAY[%L]::uuid[], ''Not found in the statement'') r', v_c4), '1/0');
  PERFORM public._t_unchanged('bulk reject', v_cycle, v_before);

  -- ===== 5. Verify, then reverse =====
  PERFORM public._t_as(v_admin);
  v_vp5 := (public.verify_payment_claim(v_c5, NULL)->>'verified_payment_id')::uuid;
  PERFORM public._t_expect_error(format('SELECT public.reverse_verified_payment(%L, ''no'')', v_vp5), '%at least 5 characters%');
  PERFORM public.reverse_verified_payment(v_vp5, 'Entered against the wrong member');
  PERFORM public._t_unchanged('reverse', v_cycle, v_before);

  -- ===== This month as each donor sees it is word for word the same (status, can pay, amount, shares) =====
  PERFORM public._t_as(v_a);
  IF public._t_view(v_p1) || public._t_view(v_p2) || public._t_view(v_p5) IS DISTINCT FROM v_views_a THEN
    RAISE EXCEPTION 'Assertion Failed: the current-month view of login A changed';
  END IF;
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''payment_status''', v_p1), 'NOT_PAID');
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''can_pay''', v_p1), 'true');
  -- the notice about last month is gone once nothing of it is pending
  PERFORM public._t_expect_eq(format('SELECT COALESCE(public.get_my_current_status(%L)->>''earlier_pending_cycle'', ''<none>'')', v_p1), '<none>');
  PERFORM public._t_expect_eq(format('SELECT COALESCE(public.get_my_current_status(%L)->>''earlier_pending_cycle'', ''<none>'')', v_p2), '<none>');
  PERFORM public._t_as(v_b);
  IF public._t_view(v_p3) || public._t_view(v_p4) || public._t_view(v_p6) IS DISTINCT FROM v_views_b THEN
    RAISE EXCEPTION 'Assertion Failed: the current-month view of login B changed';
  END IF;

  -- ===== Last month is closed: no new claim for it, after a rejection or a reversal =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, ''UPI'', ''240000000022'')', v_p2, v_prev), '%is not active or initialized for payments%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, ''UPI'', ''240000000055'')', v_p5, v_prev), '%is not active or initialized for payments%');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, ''UPI'', ''240000000044'')', v_p4, v_prev), '%is not active or initialized for payments%');

  -- ===== What was written belongs to last month =====
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_eq(
    format('SELECT string_agg(cycle_id || ''/'' || status || ''/'' || verified_amount, ''|'' ORDER BY verified_amount DESC, status) FROM public.verified_payments WHERE claim_id IN (%L, %L, %L)', v_c1, v_c3, v_c5),
    v_prev || '/ACTIVE/500.00|' || v_prev || '/ACTIVE/250.00|' || v_prev || '/REVERSED/250.00');
  PERFORM public._t_expect_eq(format('SELECT (public.admin_cycle_overview(%L)->''totals''->>''collected_amount'')::numeric::text', v_prev), '750.00');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''totals''->>''verified_count''', v_prev), '2');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''totals''->>''rejected_count''', v_prev), '2');
  PERFORM public._t_expect_eq(format('SELECT public.admin_cycle_overview(%L)->''totals''->>''pending_count''', v_prev), '0');
  PERFORM public._t_expect_eq(
    format('SELECT string_agg(full_name || ''/'' || payment_status, ''|'') FROM (SELECT full_name, payment_status FROM public.admin_payment_queue(NULL, NULL, false, 25, 0, %L) ORDER BY full_name) s', v_prev),
    'Bulk Reject Case/REJECTED|Bulk Verify Case/VERIFIED|Bystander/NOT_PAID|Reject Case/REJECTED|Reverse Case/REVERSED|Verify Case/VERIFIED');

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(
    format('SELECT string_agg(action || ''='' || n, ''|'' ORDER BY action) FROM (SELECT action, count(*) AS n FROM public.audit_logs WHERE actor_id = %L AND action IN (''VERIFY_PAYMENT_CLAIM'', ''REJECT_PAYMENT_CLAIM'', ''REVERSE_VERIFIED_PAYMENT'') AND target_id <> %L GROUP BY action) s', v_admin, v_c6::text),
    'REJECT_PAYMENT_CLAIM=2|REVERSE_VERIFIED_PAYMENT=1|VERIFY_PAYMENT_CLAIM=3');
  PERFORM public._t_expect_eq(format('SELECT reason FROM public.payment_reversals WHERE verified_payment_id = %L', v_vp5), 'Entered against the wrong member');
  -- the donor's notifications name last month
  PERFORM public._t_expect_eq(
    format('SELECT count(*)::text FROM public.notifications WHERE kind IN (''PAYMENT_VERIFIED'', ''PAYMENT_REJECTED'') AND donor_profile_id IN (%L, %L, %L, %L, %L) AND body LIKE %L', v_p1, v_p2, v_p3, v_p4, v_p5, '%' || v_label || '%'),
    '5');

  -- ===== This month is still open for everyone who had not paid =====
  PERFORM public._t_as(v_a);
  PERFORM public.submit_payment_claim(v_p2, v_cycle, 'UPI', '240000000099');
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''payment_status''', v_p2), 'PENDING');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 24: earlier-month verification isolation PASSED.'; END $$;
