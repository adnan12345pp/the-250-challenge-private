-- Test Suite 17: update_donor_profile_details (owner edits name and C/o) and the 100-character bounds in
-- register_donor_profile (name 2 to 100, C/o up to 100; the same bounds as the client validators)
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
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', left(p_sql, 160), p_expected, v;
  END IF;
END;
$$;

-- register / update through format() so every length can be built with repeat()
CREATE FUNCTION public._t_reg(p_name text, p_care text)
RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  RETURN public.register_donor_profile(p_name, p_care, NULL, 1, true);
END;
$$;

CREATE FUNCTION public._t_upd(p_id uuid, p_name text, p_care text)
RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  RETURN public.update_donor_profile_details(p_id, p_name, p_care);
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1717-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1717-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1717-4bbb-bbbb-bbbbbbbbbbbb';
  v_p1 uuid; v_pb uuid; v_p100 uuid; v_pc100 uuid; v_pmb uuid; v_ppad uuid;
  v_res jsonb;
  v_phone_before text; v_ref_before text; v_upd_before timestamptz;
  v_alloc int; v_profiles int;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin17@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a17@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b17@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 17') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- ===== register_donor_profile: name 2 to 100, C/o up to 100 =====
  PERFORM public._t_as(v_a);
  v_p1 := (public.register_donor_profile('Amina Khan', 'Mr Hameed', '+919876543217', 1, true)->>'profile_id')::uuid;
  v_p100 := (public._t_reg(repeat('a', 100), NULL)->>'profile_id')::uuid;            -- 100 characters: accepted
  v_pc100 := (public._t_reg('Care Hundred', repeat('c', 100))->>'profile_id')::uuid;  -- C/o 100 characters: accepted
  v_pmb := (public._t_reg(repeat(chr(233), 100), repeat(chr(233), 100))->>'profile_id')::uuid;  -- 100 multibyte characters: accepted
  v_ppad := (public._t_reg('  ' || repeat('p', 100) || '  ', NULL)->>'profile_id')::uuid;  -- padding is trimmed first: accepted

  PERFORM public._t_as(NULL, 'postgres');
  SELECT count(*), public.allocated_shares() INTO v_profiles, v_alloc FROM public.donor_profiles WHERE account_id = v_a;
  IF v_profiles <> 5 OR v_alloc <> 5 THEN
    RAISE EXCEPTION 'Assertion Failed: expected 5 profiles / 5 shares, got % / %', v_profiles, v_alloc;
  END IF;
  PERFORM public._t_expect_eq(format('SELECT length(full_name)::text FROM public.donor_profiles WHERE id = %L', v_ppad), '100');

  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public._t_reg(%L, NULL)', repeat('a', 101)), '%Name must be at most 100 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_reg(%L, NULL)', repeat(chr(233), 101)), '%Name must be at most 100 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_reg(%L, %L)', 'Valid Name', repeat('c', 101)), '%Care of must be at most 100 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_reg(%L, %L)', 'Valid Name', repeat(chr(233), 101)), '%Care of must be at most 100 characters%');
  PERFORM public._t_expect_error('SELECT public._t_reg(''A'', NULL)', '%Name must be at least 2 characters%');
  -- the rejected calls created nothing and consumed no capacity
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.donor_profiles WHERE account_id = %L', v_b), '0');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '5');

  PERFORM public._t_as(v_b);
  v_pb := (public.register_donor_profile('Bilal Ahmed', NULL, '+919876543218', 1, true)->>'profile_id')::uuid;

  -- ===== update_donor_profile_details: the owner edits name and C/o =====
  PERFORM public._t_as(NULL, 'postgres');
  -- now() is fixed inside this transaction, so age the row first to be able to see updated_at move
  UPDATE public.donor_profiles SET updated_at = now() - interval '1 day' WHERE id = v_p1;
  SELECT phone_number, payment_ref, updated_at INTO v_phone_before, v_ref_before, v_upd_before
  FROM public.donor_profiles WHERE id = v_p1;

  PERFORM public._t_as(v_a);
  v_res := public._t_upd(v_p1, '  Amina K Khan  ', ' Mr Hameed Khan ');
  IF (v_res->>'success')::boolean IS NOT TRUE OR (v_res->>'changed')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: owner update should succeed and report changed, got %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT full_name || ''|'' || care_of FROM public.donor_profiles WHERE id = %L', v_p1), 'Amina K Khan|Mr Hameed Khan');
  -- phone and payment reference are untouched, updated_at moved
  PERFORM public._t_expect_eq(format('SELECT phone_number FROM public.donor_profiles WHERE id = %L', v_p1), v_phone_before);
  PERFORM public._t_expect_eq(format('SELECT payment_ref FROM public.donor_profiles WHERE id = %L', v_p1), v_ref_before);
  IF NOT EXISTS (SELECT 1 FROM public.donor_profiles WHERE id = v_p1 AND updated_at > v_upd_before) THEN
    RAISE EXCEPTION 'Assertion Failed: updated_at did not move.';
  END IF;
  -- audit row with old and new values
  PERFORM public._t_expect_eq(
    format('SELECT (details->>''old_name'') || ''>'' || (details->>''new_name'') || ''|'' || (details->>''old_care_of'') || ''>'' || (details->>''new_care_of'') FROM public.audit_logs WHERE action = ''UPDATE_DONOR_PROFILE_DETAILS'' AND target_id = %L', v_p1::text),
    'Amina Khan>Amina K Khan|Mr Hameed>Mr Hameed Khan');

  -- the same values again: no change, no extra audit row
  PERFORM public._t_as(v_a);
  v_res := public._t_upd(v_p1, 'Amina K Khan', 'Mr Hameed Khan');
  IF (v_res->>'changed')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: identical values should report changed = false, got %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''UPDATE_DONOR_PROFILE_DETAILS'' AND target_id = %L', v_p1::text), '1');

  -- a blank C/o clears it (NULL), and that is a change
  PERFORM public._t_as(v_a);
  v_res := public._t_upd(v_p1, 'Amina K Khan', '   ');
  IF (v_res->>'changed')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: clearing C/o should be a change, got %', v_res;
  END IF;
  v_res := public._t_upd(v_p1, 'Amina K Khan', NULL);
  IF (v_res->>'changed')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: NULL C/o after a cleared C/o should be no change, got %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT (care_of IS NULL)::text FROM public.donor_profiles WHERE id = %L', v_p1), 'true');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''UPDATE_DONOR_PROFILE_DETAILS'' AND target_id = %L', v_p1::text), '2');

  -- ===== bounds on update (same as register) =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, 'A'), '%Name must be at least 2 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, ' A '), '%Name must be at least 2 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, ''), '%Name must be at least 2 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, NULL, NULL)', v_p1), '%Name must be at least 2 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, repeat('a', 101)), '%Name must be at most 100 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, repeat(chr(233), 101)), '%Name must be at most 100 characters%');
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, %L)', v_p1, 'Amina K Khan', repeat('c', 101)), '%Care of must be at most 100 characters%');
  -- exactly 100 is accepted for both, also with multibyte characters and padding
  PERFORM public._t_upd(v_p1, repeat('a', 100), repeat('c', 100));
  -- (C/o uses chr(232), not chr(233): another profile of this login is already 100 x chr(233) / 100 x chr(233), and since
  -- migration 20261129000001 the same name and C/o twice on one login is refused)
  PERFORM public._t_upd(v_p1, repeat(chr(233), 100), repeat(chr(232), 100));
  PERFORM public._t_upd(v_p1, ' ' || repeat('n', 100) || ' ', ' ' || repeat('c', 100) || ' ');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT length(full_name)::text || ''/'' || length(care_of)::text FROM public.donor_profiles WHERE id = %L', v_p1), '100/100');
  -- rejected calls changed nothing and wrote no audit row (3 successful changes above + the 2 earlier)
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''UPDATE_DONOR_PROFILE_DETAILS'' AND target_id = %L', v_p1::text), '5');

  -- ===== only the owner: other accounts, the admin, anon and unknown ids =====
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, 'Hijacked Name'), 'Profile not found or unauthorized%');
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public._t_upd(%L, %L, NULL)', v_p1, 'Admin Edit'), 'Profile not found or unauthorized%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile_details(%L, %L, NULL)', v_p1, 'Anon Edit'), '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT public._t_upd(''00000000-0000-0000-0000-000000000000'', ''Nobody'', NULL)', 'Profile not found or unauthorized%');
  PERFORM public._t_expect_error('SELECT public._t_upd(NULL, ''Nobody'', NULL)', 'Profile not found or unauthorized%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT length(full_name)::text FROM public.donor_profiles WHERE id = %L', v_p1), '100');
  -- B's own profile is untouched by all of that
  PERFORM public._t_expect_eq(format('SELECT full_name FROM public.donor_profiles WHERE id = %L', v_pb), 'Bilal Ahmed');

  -- B edits its own profile independently
  PERFORM public._t_as(v_b);
  v_res := public._t_upd(v_pb, 'Bilal A Ahmed', NULL);
  IF (v_res->>'changed')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: B could not edit own profile: %', v_res;
  END IF;

  -- ===== a deactivated profile can still be edited =====
  PERFORM public._t_as(v_a);
  PERFORM public.deactivate_donor_profile(v_p100);
  v_res := public._t_upd(v_p100, 'Deactivated But Editable', 'Kept Care Of');
  IF (v_res->>'changed')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: a deactivated profile should be editable, got %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT is_active::text FROM public.donor_profiles WHERE id = %L', v_p100), 'false');

  -- ===== the legacy RPC stays admin only; the new one is not callable without a session =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_p1, 'Owner Phone Change', '+919999999999'), 'Unauthorized: Administrative privileges required.');

  RAISE NOTICE 'Test Suite 17: edit profile and name bounds checks PASSED.';
END;
$$;

ROLLBACK;
