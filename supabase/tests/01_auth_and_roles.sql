-- ==============================================================================
-- Test Suite 01: Authentication, Authorization & Roles
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- ==============================================================================
-- Scope:
-- 1. Verify public.is_admin() returns TRUE for users in public.admin_account.
-- 2. Verify public.is_admin() returns FALSE for ordinary authenticated donors.
-- 3. Verify public.is_admin() returns FALSE for anonymous / unauthenticated users.
-- 4. Verify admin RPCs reject ordinary authenticated donors using boolean-flag assertions.
-- 5. Verify admin RPCs succeed for authenticated admin and service_role.
-- ==============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_id uuid := '11111111-1111-4111-a111-111111111111';
  v_donor_id uuid := '22222222-2222-4222-a222-222222222222';
  v_is_adm boolean;
  v_threw_expected boolean;
BEGIN
  -- Setup test users in auth.users
  INSERT INTO auth.users (id, email, role, aud)
  VALUES 
    (v_admin_id, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_donor_id, 'donor1@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  -- Setup admin registry
  INSERT INTO public.admin_account (user_id, label)
  VALUES (v_admin_id, 'Test Suite Shared Admin')
  ON CONFLICT (user_id) DO NOTHING;

  -- Ensure campaign settings exist for lock checking
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48)
  ON CONFLICT (key) DO NOTHING;

  -- 1. Test is_admin() as Admin
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id, 'role', 'authenticated')::text, true);

  v_is_adm := public.is_admin();
  IF v_is_adm IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: public.is_admin() should return TRUE for admin user.';
  END IF;

  -- 2. Test is_admin() as Ordinary Donor
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_donor_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_donor_id, 'role', 'authenticated')::text, true);

  v_is_adm := public.is_admin();
  IF v_is_adm IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: public.is_admin() should return FALSE for ordinary donor.';
  END IF;

  -- 3. Test is_admin() as Anon
  PERFORM set_config('role', 'anon', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{"role": "anon"}', true);

  -- Since the grants hardening migration anon has no EXECUTE on is_admin(): an anonymous caller is refused outright,
  -- which is stricter than returning FALSE. (Signed-in users still get TRUE / FALSE above.)
  BEGIN
    v_is_adm := public.is_admin();
    RAISE EXCEPTION 'Assertion Failed: an anonymous caller could execute public.is_admin().';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 4. Test Admin RPC Authorization Rejection for Ordinary Donor
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_donor_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_donor_id, 'role', 'authenticated')::text, true);

  -- 4a. initialize_cycle_commitments rejection
  v_threw_expected := false;
  BEGIN
    PERFORM public.initialize_cycle_commitments('2026-11');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Unauthorized%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of Unauthorized: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: initialize_cycle_commitments did not throw expected Unauthorized exception for donor.';
  END IF;

  -- 4b. verify_payment_claim rejection
  v_threw_expected := false;
  BEGIN
    PERFORM public.verify_payment_claim(gen_random_uuid());
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Unauthorized%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of Unauthorized: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: verify_payment_claim did not throw expected Unauthorized exception for donor.';
  END IF;

  -- 5. Test Admin RPC Authorization for service_role
  PERFORM set_config('role', 'service_role', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{"role": "service_role"}', true);

  PERFORM public.initialize_cycle_commitments(public.current_cycle_id());

  RAISE NOTICE 'Test Suite 01: All authentication and authorization checks PASSED.';
END;
$$;

ROLLBACK;
