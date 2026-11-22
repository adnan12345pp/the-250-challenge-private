-- Test Suite 21: Release login (admin_login_impact, release_login_core) and the register_donor_profile guard
-- for a login whose auth user is deleted or banned (stale token still valid).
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

-- like _t_expect_error, but checks the HINT (the stable code the Edge Function reads)
CREATE FUNCTION public._t_expect_hint(p_sql text, p_hint text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_hint text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_hint = PG_EXCEPTION_HINT;
    IF v_hint = p_hint THEN RETURN; END IF;
    RAISE EXCEPTION 'Unexpected hint for [%]: % (expected %), error: %', left(p_sql, 120), COALESCE(v_hint, '<null>'), p_hint, SQLERRM;
  END;
  RAISE EXCEPTION 'Assertion Failed: no error for [%] (expected hint %)', left(p_sql, 120), p_hint;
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

DO $$
DECLARE
  v_admin uuid := '11111111-2121-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-2121-4aaa-aaaa-aaaaaaaaaaaa';   -- the squatter login (two profiles)
  v_b uuid := 'bbbbbbbb-2121-4bbb-bbbb-bbbbbbbbbbbb';   -- a login with verified money
  v_c uuid := 'cccccccc-2121-4ccc-cccc-cccccccccccc';   -- a clean unpaid login
  v_f uuid := 'ffffffff-2121-4fff-ffff-ffffffffffff';   -- fills the campaign
  v_o uuid := '00000000-2121-4000-8000-000000000001';   -- the real owner of the squatted number
  v_cycle text := public.current_cycle_id();
  v_pa1 uuid; v_pa2 uuid; v_pb1 uuid; v_pc1 uuid; v_pc2 uuid; v_pf uuid; v_po uuid; v_nologin uuid;
  v_ca1 uuid; v_ca2 uuid; v_cb1 uuid;
  v_snap_before text;
  v_res jsonb;
  v_remaining_before int;
BEGIN
  INSERT INTO auth.users (id, email, role, aud, phone) VALUES
    (v_admin, 'admin21@alathariya.org', 'authenticated', 'authenticated', NULL),
    (v_a, 'a21@alathariya.org', 'authenticated', 'authenticated', '919876543101'),
    (v_b, 'b21@alathariya.org', 'authenticated', 'authenticated', '919876543102'),
    (v_c, 'c21@alathariya.org', 'authenticated', 'authenticated', '919876543103'),
    (v_f, 'f21@alathariya.org', 'authenticated', 'authenticated', NULL),
    (v_o, 'o21@alathariya.org', 'authenticated', 'authenticated', NULL)
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 21') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture =====
  PERFORM public._t_as(v_a);
  v_pa1 := (public.register_donor_profile('Squatter One', NULL, '+919876543101', 3, true)->>'profile_id')::uuid;
  v_pa2 := (public.register_donor_profile('Squatter Two', 'Fake C/o', '+919876543101', 2, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_pb1 := (public.register_donor_profile('Verified Payer', NULL, '+919876543102', 4, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_c);
  v_pc1 := (public.register_donor_profile('Clean One', NULL, '+919876543103', 1, true)->>'profile_id')::uuid;
  v_pc2 := (public.register_donor_profile('Clean Two', NULL, '+919876543103', 2, true)->>'profile_id')::uuid;
  -- fill the campaign: 3 shares stay free (3 + 2 + 4 + 1 + 2 = 12 taken, filler takes 3985)
  PERFORM public._t_as(v_f);
  v_pf := (public.register_donor_profile('Filler', NULL, NULL, 3985, true)->>'profile_id')::uuid;

  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  -- claims: A has a PENDING one (PA1) and a rejected one (PA2); B has a verified one
  PERFORM public._t_as(v_a);
  v_ca1 := (public.submit_payment_claim(v_pa1, v_cycle, 'UPI', '210000000001')->>'claim_id')::uuid;
  v_ca2 := (public.submit_payment_claim(v_pa2, v_cycle, 'UPI', '210000000002')->>'claim_id')::uuid;
  PERFORM public._t_as(v_b);
  v_cb1 := (public.submit_payment_claim(v_pb1, v_cycle, 'UPI', '210000000003')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_ca2, 'Not found in the statement');
  PERFORM public.verify_payment_claim(v_cb1, NULL);

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '3');

  -- ===== 1. admin_login_impact =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''has_login''', v_pa1), 'true');
  PERFORM public._t_expect_eq(format('SELECT jsonb_array_length(public.admin_login_impact(%L)->''profiles'')::text', v_pa1), '2');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->''claim_counts''->>''PENDING''', v_pa1), '1');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->''claim_counts''->>''REJECTED''', v_pa1), '1');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''verified_count''', v_pa1), '0');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''active_shares''', v_pa1), '5');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''can_release''', v_pa1), 'false');   -- a pending claim blocks
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''needs_override''', v_pa1), 'false');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''login_phone''', v_pa1), '+919876543101');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''login_phone_masked''', v_pa1), '+********3101');
  -- from either profile of the login the answer is the same login
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''active_shares''', v_pa2), '5');
  -- verified money
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''verified_count''', v_pb1), '1');
  PERFORM public._t_expect_eq(format('SELECT (public.admin_login_impact(%L)->>''verified_total'')::numeric::text', v_pb1), '1000.00');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''needs_override''', v_pb1), 'true');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''can_release''', v_pb1), 'true');
  -- a clean login
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''can_release''', v_pc1), 'true');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''needs_override''', v_pc1), 'false');
  -- input checks
  PERFORM public._t_expect_error('SELECT public.admin_login_impact(NULL)', '%Donor profile ID is required%');
  PERFORM public._t_expect_error('SELECT public.admin_login_impact(''99999999-9999-4999-8999-999999999999'')', '%Donor profile not found%');
  -- access
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.admin_login_impact(%L)', v_pa1), '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.admin_login_impact(%L)', v_pa1), 'Unauthorized%');

  -- ===== 2. the core is internal: no client can call it =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public.release_login_core(%L, false, %L)', v_pa1, v_admin), '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.release_login_core(%L, false, %L)', v_pa1, v_admin), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public._account_is_usable(%L)', v_a), '%permission denied%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.release_login_core(%L, false, NULL)', v_pa1), '%permission denied%');

  -- ===== 3. a PENDING claim blocks the release, and nothing changes =====
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_hint(format('SELECT public.release_login_core(%L, false, %L)', v_pa1, v_admin), 'pending_claim');
  -- ... also with the override (the override is only for verified money)
  PERFORM public._t_expect_hint(format('SELECT public.release_login_core(%L, true, %L)', v_pa1, v_admin), 'pending_claim');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.donor_profiles WHERE account_id = %L AND is_active', v_a), '2');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', '0');

  -- the admin rejects the pending claim; now the login can go
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_ca1, 'Squatter, not a real payment');

  -- snapshots before
  PERFORM public._t_as(NULL, 'postgres');
  SELECT string_agg(donor_profile_id::text || '/' || committed_shares || '/' || expected_amount, '|' ORDER BY donor_profile_id)
    INTO v_snap_before
  FROM public.cycle_commitments WHERE donor_profile_id IN (v_pa1, v_pa2);

  -- ===== 4. release of the squatter login =====
  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.release_login_core(v_pa1, false, v_admin);
  IF v_res->>'status' <> 'RELEASED' OR (v_res->>'released_profiles')::int <> 2 OR (v_res->>'freed_shares')::int <> 5 THEN
    RAISE EXCEPTION 'Assertion Failed: release result wrong: %', v_res;
  END IF;

  PERFORM public._t_as(NULL, 'postgres');
  -- both profiles: inactive from this month, no login
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.donor_profiles WHERE id IN (%L, %L) AND NOT is_active AND account_id IS NULL AND deactivated_from_cycle = %L', v_pa1, v_pa2, v_cycle), '2');
  -- commitments ended now, nothing queued
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.commitments WHERE donor_profile_id IN (%L, %L) AND status = ''ENDED'' AND end_cycle_id = %L AND next_shares_count IS NULL', v_pa1, v_pa2, v_cycle), '2');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.commitments WHERE donor_profile_id IN (%L, %L) AND status = ''ACTIVE''', v_pa1, v_pa2), '0');
  -- the shares are back (shared capacity helper): 3 + 5
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '8');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(true)::text', '8');
  -- snapshots untouched
  PERFORM public._t_expect_eq(
    format('SELECT string_agg(donor_profile_id::text || ''/'' || committed_shares || ''/'' || expected_amount, ''|'' ORDER BY donor_profile_id) FROM public.cycle_commitments WHERE donor_profile_id IN (%L, %L)', v_pa1, v_pa2),
    v_snap_before);
  -- claims and history kept (the rejected ones stay readable)
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.payment_claims WHERE donor_profile_id IN (%L, %L)', v_pa1, v_pa2), '2');
  -- exactly one audit row with the facts and no secret
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', '1');
  PERFORM public._t_expect_eq(format('SELECT actor_id::text || ''/'' || target_type || ''/'' || target_id FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN'''), v_admin::text || '/ACCOUNT/' || v_a::text);
  PERFORM public._t_expect_eq('SELECT (details->>''profile_count'') || ''/'' || (details->>''freed_shares'') || ''/'' || (details->>''override'') || ''/'' || (details->>''phone_masked'') FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', '2/5/false/+********3101');
  PERFORM public._t_expect_eq('SELECT (details->''profile_ids'' ? ' || quote_literal(v_pa1::text) || ')::text FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', 'true');
  PERFORM public._t_expect_eq('SELECT (details::text ~* ''password'')::text FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', 'false');

  -- ===== 5. second call: clean "already released", no second audit row, the account id comes back =====
  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.release_login_core(v_pa1, false, v_admin);
  IF v_res->>'status' <> 'ALREADY_RELEASED' OR v_res->>'account_id' <> v_a::text OR (v_res->>'released_profiles')::int <> 0 THEN
    RAISE EXCEPTION 'Assertion Failed: second release should be clean: %', v_res;
  END IF;
  v_res := public.release_login_core(v_pa2, true, v_admin);   -- the other profile of the same login, even with the override
  IF v_res->>'status' <> 'ALREADY_RELEASED' THEN
    RAISE EXCEPTION 'Assertion Failed: release from the other profile should be clean: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', '1');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '8');

  -- admin views after the release: no login, deactivated; the impact says nothing is left to release
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''has_login''', v_pa1), 'false');
  PERFORM public._t_expect_eq(format('SELECT public.admin_login_impact(%L)->>''can_release''', v_pa1), 'false');
  PERFORM public._t_expect_eq('SELECT has_login::text || ''/'' || status FROM public.admin_profile_directory(''squatter one'')', 'false/DEACTIVATED');
  -- an unpaid-deactivated profile stays out of the queue by default (the rejected claims are history now)
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.admin_payment_queue(NULL, ''squatter'')', '0');

  -- ===== 6. the real owner of the number registers; the freed shares are usable =====
  PERFORM public._t_as(v_o);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Real Owner'', NULL, ''+919876543101'', 9, true)', '%Not enough shares available. Remaining: 8%');
  v_po := (public.register_donor_profile('Real Owner', NULL, '+919876543101', 5, true)->>'profile_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '3');
  -- the number is on the released profiles and on the new one: nothing is unique on it
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.donor_profiles WHERE phone_number = ''+919876543101''', '3');

  -- ===== 7. verified money needs the explicit override =====
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_hint(format('SELECT public.release_login_core(%L, false, %L)', v_pb1, v_admin), 'needs_override');
  PERFORM public._t_expect_hint(format('SELECT public.release_login_core(%L, NULL, %L)', v_pb1, v_admin), 'needs_override');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.donor_profiles WHERE account_id = %L AND is_active', v_b), '1');
  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.release_login_core(v_pb1, true, v_admin);
  IF v_res->>'status' <> 'RELEASED' OR (v_res->>'freed_shares')::int <> 4 OR (v_res->>'verified_count')::int <> 1 OR (v_res->>'override')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: override release wrong: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT (details->>''override'') || ''/'' || (details->>''verified_count'') || ''/'' || (details->>''verified_total'') FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN'' AND target_id = ' || quote_literal(v_b::text), 'true/1/1000.00');
  -- the verified payment itself is untouched (money history stays)
  PERFORM public._t_expect_eq(format('SELECT status FROM public.verified_payments WHERE donor_profile_id = %L', v_pb1), 'ACTIVE');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '7');

  -- ===== 8. a clean login, released without the override =====
  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.release_login_core(v_pc2, false, v_admin);
  IF v_res->>'status' <> 'RELEASED' OR (v_res->>'released_profiles')::int <> 2 OR (v_res->>'freed_shares')::int <> 3 THEN
    RAISE EXCEPTION 'Assertion Failed: clean release wrong: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '10');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.audit_logs WHERE action = ''ADMIN_RELEASE_LOGIN''', '3');
  -- a profile that was already deactivated before keeps its own deactivation cycle (not rewritten)
  PERFORM public._t_expect_eq(format('SELECT deactivated_from_cycle FROM public.donor_profiles WHERE id = %L', v_pa1), v_cycle);

  -- ===== 9. refusals that are not a release =====
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_hint('SELECT public.release_login_core(NULL, false, NULL)', 'invalid_profile_id');
  PERFORM public._t_expect_hint('SELECT public.release_login_core(''99999999-9999-4999-8999-999999999999'', false, NULL)', 'profile_not_found');
  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.donor_profiles (account_id, full_name, phone_number) VALUES (NULL, 'Never Had A Login', '+919876543199') RETURNING id INTO v_nologin;
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public._t_expect_hint(format('SELECT public.release_login_core(%L, false, NULL)', v_nologin), 'profile_has_no_login');

  -- ===== 10. the register guard: a deleted or banned login is refused, token still valid =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._account_is_usable(%L)::text', v_f), 'true');
  PERFORM public._t_expect_eq('SELECT public._account_is_usable(NULL)::text', 'false');
  PERFORM public._t_expect_eq('SELECT public._account_is_usable(''99999999-9999-4999-8999-999999999999'')::text', 'false');
  -- soft delete: deleted_at set, the caller's JWT claims are still perfectly valid
  UPDATE auth.users SET deleted_at = now() WHERE id = v_o;
  PERFORM public._t_as(v_o);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Stale Token'', NULL, NULL, 1, true)', '%This login is no longer active%');
  -- nothing was created
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.donor_profiles WHERE account_id = %L', v_o), '1');
  -- banned in the future: refused; ban already over: allowed
  UPDATE auth.users SET deleted_at = NULL, banned_until = now() + interval '1 day' WHERE id = v_o;
  PERFORM public._t_as(v_o);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Banned'', NULL, NULL, 1, true)', '%This login is no longer active%');
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE auth.users SET banned_until = now() - interval '1 hour' WHERE id = v_o;
  PERFORM public._t_as(v_o);
  PERFORM public.register_donor_profile('Back Again', NULL, NULL, 1, true);
  -- a normal login is unaffected (its profiles were released, the login itself is fine)
  PERFORM public._t_as(v_c);
  PERFORM public.register_donor_profile('Still Fine', NULL, NULL, 1, true);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.donor_profiles WHERE account_id = %L AND is_active', v_c), '1');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 21: release login, impact and the register guard PASSED.'; END $$;
