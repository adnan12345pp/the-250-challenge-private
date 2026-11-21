-- Test Suite 14: stable payment reference per donor profile (payment_ref)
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
  v_admin uuid := '11111111-1414-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1414-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1414-4bbb-bbbb-bbbbbbbbbbbb';
  v_cycle text := public.current_cycle_id();
  v_a1 uuid; v_a2 uuid; v_b1 uuid;
  v_ref_a1 text; v_ref_a2 text; v_ref_b1 text;
  v_x uuid; v_y uuid;
  v_ref_x text; v_ref_y text;
  v_n int;
  v_distinct int;
  v_res jsonb;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin14@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a14@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b14@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 14')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;
  INSERT INTO public.campaign_info (key) VALUES ('main_campaign') ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Registered profiles get a code automatically =====
  PERFORM public._t_as(v_a);
  v_a1 := (public.register_donor_profile('Amina Khan', NULL, '+919876543211', 2, true)->>'profile_id')::uuid;
  v_a2 := (public.register_donor_profile('Zaid Khan', NULL, '+919876543212', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_b1 := (public.register_donor_profile('Bilal Ahmed', NULL, '+919876543213', 3, true)->>'profile_id')::uuid;

  PERFORM public._t_as(NULL, 'postgres');
  SELECT payment_ref INTO v_ref_a1 FROM public.donor_profiles WHERE id = v_a1;
  SELECT payment_ref INTO v_ref_a2 FROM public.donor_profiles WHERE id = v_a2;
  SELECT payment_ref INTO v_ref_b1 FROM public.donor_profiles WHERE id = v_b1;

  IF v_ref_a1 IS NULL OR v_ref_a2 IS NULL OR v_ref_b1 IS NULL THEN
    RAISE EXCEPTION 'Assertion Failed: a registered profile has no payment_ref (%, %, %)', v_ref_a1, v_ref_a2, v_ref_b1;
  END IF;
  IF v_ref_a1 = v_ref_a2 OR v_ref_a1 = v_ref_b1 OR v_ref_a2 = v_ref_b1 THEN
    RAISE EXCEPTION 'Assertion Failed: payment_ref values are not distinct';
  END IF;

  -- Format: 6 characters, none of I, L, O, 0, 1
  IF v_ref_a1 !~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$' THEN
    RAISE EXCEPTION 'Assertion Failed: payment_ref % has a wrong format', v_ref_a1;
  END IF;

  -- ===== Bulk: many profiles, all codes present, valid and distinct =====
  INSERT INTO public.donor_profiles (account_id, full_name, phone_number)
  SELECT NULL, 'Bulk profile ' || g, NULL FROM generate_series(1, 400) g;

  SELECT count(*), count(DISTINCT payment_ref) INTO v_n, v_distinct FROM public.donor_profiles;
  IF v_n <> 403 THEN
    RAISE EXCEPTION 'Assertion Failed: expected 403 profiles, got %', v_n;
  END IF;
  IF v_distinct <> v_n THEN
    RAISE EXCEPTION 'Assertion Failed: % profiles but % distinct payment_ref (NULL or duplicate)', v_n, v_distinct;
  END IF;
  PERFORM public._t_expect_eq(
    'SELECT count(*)::text FROM public.donor_profiles WHERE payment_ref IS NULL OR payment_ref !~ ''^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$''',
    '0');
  PERFORM public._t_expect_eq(
    'SELECT count(*)::text FROM public.donor_profiles WHERE payment_ref ~ ''[ILO01]''', '0');

  -- ===== Uniqueness and format are enforced by the database =====
  PERFORM public._t_expect_error(
    format('INSERT INTO public.donor_profiles (full_name, payment_ref) VALUES (%L, %L)', 'Duplicate ref', v_ref_a1),
    '%duplicate key%');
  PERFORM public._t_expect_error(
    'INSERT INTO public.donor_profiles (full_name, payment_ref) VALUES (''Bad ref'', ''ABCDE0'')',
    '%violates check constraint%');
  PERFORM public._t_expect_error(
    'INSERT INTO public.donor_profiles (full_name, payment_ref) VALUES (''Short ref'', ''ABCDE'')',
    '%violates check constraint%');

  -- ===== The code never changes once set =====
  PERFORM public._t_expect_error(
    format('UPDATE public.donor_profiles SET payment_ref = %L WHERE id = %L', 'AAAAAA', v_a1),
    '%payment_ref cannot be changed%');
  PERFORM public._t_expect_error(
    format('UPDATE public.donor_profiles SET payment_ref = NULL WHERE id = %L', v_a1),
    '%payment_ref cannot be changed%');
  -- Writing the same value, or other columns, is fine
  UPDATE public.donor_profiles SET payment_ref = payment_ref WHERE id = v_a1;
  UPDATE public.donor_profiles SET full_name = 'Amina K Khan' WHERE id = v_a1;
  PERFORM public._t_expect_eq(format('SELECT payment_ref FROM public.donor_profiles WHERE id = %L', v_a1), v_ref_a1);

  -- ===== NULL -> value is allowed once (backfill path) =====
  ALTER TABLE public.donor_profiles DISABLE TRIGGER trg_donor_profiles_assign_payment_ref;
  INSERT INTO public.donor_profiles (full_name) VALUES ('No code yet') RETURNING id INTO v_x;
  ALTER TABLE public.donor_profiles ENABLE TRIGGER trg_donor_profiles_assign_payment_ref;
  PERFORM public._t_expect_eq(format('SELECT COALESCE(payment_ref, ''NULL'') FROM public.donor_profiles WHERE id = %L', v_x), 'NULL');

  UPDATE public.donor_profiles SET payment_ref = 'ZZZZZZ' WHERE id = v_x;
  PERFORM public._t_expect_eq(format('SELECT payment_ref FROM public.donor_profiles WHERE id = %L', v_x), 'ZZZZZZ');
  PERFORM public._t_expect_error(
    format('UPDATE public.donor_profiles SET payment_ref = %L WHERE id = %L', 'YYYYYY', v_x),
    '%payment_ref cannot be changed%');

  -- generate_payment_ref on a profile that already has a code returns it and changes nothing
  PERFORM public._t_expect_eq(format('SELECT public.generate_payment_ref(%L)', v_x), 'ZZZZZZ');

  -- ===== generate_payment_ref retries on unique_violation =====
  -- With the same random seed the generator proposes the same first candidate twice. The second profile's
  -- first candidate is therefore already taken, and it must retry and still end up with a different code.
  ALTER TABLE public.donor_profiles DISABLE TRIGGER trg_donor_profiles_assign_payment_ref;
  INSERT INTO public.donor_profiles (full_name) VALUES ('Seed one') RETURNING id INTO v_x;
  INSERT INTO public.donor_profiles (full_name) VALUES ('Seed two') RETURNING id INTO v_y;
  ALTER TABLE public.donor_profiles ENABLE TRIGGER trg_donor_profiles_assign_payment_ref;

  PERFORM setseed(0.4242);
  v_ref_x := public.generate_payment_ref(v_x);
  PERFORM setseed(0.4242);
  v_ref_y := public.generate_payment_ref(v_y);
  IF v_ref_x IS NULL OR v_ref_y IS NULL OR v_ref_x = v_ref_y THEN
    RAISE EXCEPTION 'Assertion Failed: retry on collision failed (first %, second %)', v_ref_x, v_ref_y;
  END IF;
  PERFORM public._t_expect_eq(format('SELECT payment_ref FROM public.donor_profiles WHERE id = %L', v_y), v_ref_y);

  -- ===== Internal functions are not callable by clients =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.generate_payment_ref(%L)', v_a1), '%permission denied%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.generate_payment_ref(%L)', v_a1), '%permission denied%');

  -- ===== get_my_current_status returns the owner's own code only =====
  PERFORM public._t_as(v_a);
  v_res := public.get_my_current_status(v_a1);
  IF v_res->>'payment_ref' IS DISTINCT FROM v_ref_a1 THEN
    RAISE EXCEPTION 'Assertion Failed: status payment_ref % expected %', v_res->>'payment_ref', v_ref_a1;
  END IF;
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_b1), 'Profile not found or unauthorized%');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_a1), 'Profile not found or unauthorized%');

  -- ===== Admin claim data shows the reference (hint) and the UTR together =====
  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(v_a);
  PERFORM public.submit_payment_claim(v_a1, v_cycle, 'UPI', '123456789012');

  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(
    format('SELECT payment_ref FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_a1), v_ref_a1);
  PERFORM public._t_expect_eq(
    format('SELECT reference_no FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_a1), '123456789012');
  PERFORM public._t_expect_eq(
    format('SELECT payment_ref FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_b1), v_ref_b1);
  PERFORM public._t_expect_eq(
    format('SELECT COALESCE(reference_no, ''none'') FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_b1), 'none');

  -- Non-admins still cannot read the admin list
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, NULL, NULL, 10, 0)', 'Unauthorized%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, NULL, NULL, 10, 0)', '%permission denied%');

  RAISE NOTICE 'Test Suite 14: payment reference checks PASSED.';
END;
$$;

ROLLBACK;
