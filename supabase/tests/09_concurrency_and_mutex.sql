-- Test Suite 09 (part A): campaign mutex fail-fast
-- Real two-session racing is in 09b_race_last_share.sql + scripts/race-last-share.ps1.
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
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_d uuid := '99999999-9999-4999-a999-999999999999';
  v_cycle text := public.current_cycle_id();
  v_p1 uuid;
  v_p2 uuid;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_d, 'donor_mutex@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- ===== Valid prerequisites (done while the lock row still exists) =====
  PERFORM public._t_as(v_d);
  v_p1 := (public.register_donor_profile('Mutex P1', NULL, '+919876543281', 2, true)->>'profile_id')::uuid;
  v_p2 := (public.register_donor_profile('Mutex P2', NULL, '+919876543282', 1, true)->>'profile_id')::uuid;
  PERFORM public.deactivate_donor_profile(v_p2);   -- P2 is now a valid reactivate target

  -- ===== lock_campaign() succeeds while the row exists =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count('SELECT 1 FROM public.campaign_admin_settings WHERE key = ''main_campaign''', 1);
  PERFORM public.lock_campaign();

  -- ===== Remove the lock row: every capacity function must fail fast =====
  DELETE FROM public.campaign_admin_settings WHERE key = 'main_campaign';
  PERFORM public._t_expect_count('SELECT 1 FROM public.campaign_admin_settings WHERE key = ''main_campaign''', 0);

  PERFORM public._t_expect_error('SELECT public.lock_campaign()', '%lock row%missing%');

  PERFORM public._t_as(v_d);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Mutex P3'', NULL, NULL, 1, true)', '%lock row%missing%');
  PERFORM public._t_expect_error(format('SELECT public.deactivate_donor_profile(%L)', v_p1), '%lock row%missing%');
  PERFORM public._t_expect_error(format('SELECT public.reactivate_donor_profile(%L)', v_p2), '%lock row%missing%');

  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error(format('SELECT public.initialize_cycle_commitments(%L)', v_cycle), '%lock row%missing%');

  -- ===== Restore the row =====
  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48);
  PERFORM public._t_expect_count('SELECT 1 FROM public.campaign_admin_settings WHERE key = ''main_campaign''', 1);
  PERFORM public.lock_campaign();

  RAISE NOTICE 'Test Suite 09: campaign mutex fail-fast checks PASSED.';
END;
$$;

ROLLBACK;
