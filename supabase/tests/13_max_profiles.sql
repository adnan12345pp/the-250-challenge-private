-- Test Suite 13: at most 10 donor profiles per login (register_donor_profile)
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

DO $$
DECLARE
  v_a uuid := 'aaaaaaaa-1313-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1313-4bbb-bbbb-bbbbbbbbbbbb';
  v_first uuid;
  v_i int;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_a, 'a13@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b13@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- ===== Profiles 1 to 10 are accepted =====
  PERFORM public._t_as(v_a);
  FOR v_i IN 1..10 LOOP
    IF v_i = 1 THEN
      v_first := (public.register_donor_profile('Profile ' || v_i, NULL, NULL, 1, true)->>'profile_id')::uuid;
    ELSE
      PERFORM public.register_donor_profile('Profile ' || v_i, NULL, NULL, 1, true);
    END IF;
  END LOOP;

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_a), 10);

  -- ===== The 11th is rejected and nothing is created =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Profile 11'', NULL, NULL, 1, true)',
    '%Profile limit reached%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_a), 10);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.commitments c JOIN public.donor_profiles p ON p.id = c.donor_profile_id WHERE p.account_id = %L', v_a), 10);

  -- ===== Deactivated profiles still count (unpaid deactivation is immediate) =====
  PERFORM public._t_as(v_a);
  PERFORM public.deactivate_donor_profile(v_first);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Profile 12'', NULL, NULL, 1, true)',
    '%Profile limit reached%');

  -- ===== The limit is per login: another account is not affected =====
  PERFORM public._t_as(v_b);
  PERFORM public.register_donor_profile('Other login profile', NULL, NULL, 1, true);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_b), 1);

  -- ===== The limit check comes before the capacity checks =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Too many shares'', NULL, NULL, 4000, true)',
    '%Profile limit reached%');

  RAISE NOTICE 'Test Suite 13: profile limit per login checks PASSED.';
END;
$$;

ROLLBACK;
