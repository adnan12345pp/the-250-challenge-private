-- Test Suite 02: Donor profiles, registration, multiple profiles, isolation
BEGIN;

DO $$
DECLARE
  v_admin_id uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  v_p1 uuid;
  v_p2 uuid;
  v_res jsonb;
  v_count int;
  v_threw boolean;
  v_case record;
BEGIN
  INSERT INTO auth.users (id, email, role, aud)
  VALUES
    (v_admin_id, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'donor_a@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'donor_b@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48)
  ON CONFLICT (key) DO NOTHING;

  -- 1. Register first profile as A
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  v_res := public.register_donor_profile('Ahmed', 'Father Name', '+919876543210', 2, true);
  IF (v_res->>'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: register_donor_profile should succeed, got %', v_res;
  END IF;
  v_p1 := (v_res->>'profile_id')::uuid;

  IF NOT EXISTS (
    SELECT 1 FROM public.donor_profiles
    WHERE id = v_p1 AND account_id = v_a AND care_of = 'Father Name' AND is_active = true
  ) THEN
    RAISE EXCEPTION 'Assertion Failed: profile 1 not stored correctly.';
  END IF;

  -- authenticated has no direct SELECT on commitments (RPC-only data), so the row is checked as the table owner
  PERFORM set_config('role', 'postgres', true);
  IF NOT EXISTS (
    SELECT 1 FROM public.commitments
    WHERE donor_profile_id = v_p1 AND shares_count = 2 AND status = 'ACTIVE'
  ) THEN
    RAISE EXCEPTION 'Assertion Failed: profile 1 commitment missing.';
  END IF;
  PERFORM set_config('role', 'authenticated', true);

  -- 2. Second profile on same login (no phone)
  v_res := public.register_donor_profile('Fathima', NULL, NULL, 1, true);
  IF (v_res->>'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: second profile should succeed, got %', v_res;
  END IF;
  v_p2 := (v_res->>'profile_id')::uuid;

  SELECT count(*) INTO v_count FROM public.donor_profiles WHERE account_id = v_a;
  IF v_count != 2 THEN
    RAISE EXCEPTION 'Assertion Failed: login A should own 2 profiles, got %', v_count;
  END IF;

  -- 3. Validation cases
  FOR v_case IN
    SELECT * FROM (VALUES
      ('A',     NULL::text, '+919876543210', 1,    true,  '%at least 2 characters%'),
      ('Valid', NULL::text, '+919876543210', 0,    true,  '%between 1 and 4,000%'),
      ('Valid', NULL::text, '+919876543210', 4001, true,  '%between 1 and 4,000%'),
      ('Valid', NULL::text, '+919876543210', 1,    false, '%accept the monthly commitment%'),
      ('Valid', NULL::text, '1234',          1,    true,  '%Invalid phone number format%')
    ) AS t(nm, care, phone, shares, accepted, expect)
  LOOP
    v_threw := false;
    BEGIN
      PERFORM public.register_donor_profile(v_case.nm, v_case.care, v_case.phone, v_case.shares, v_case.accepted);
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM LIKE v_case.expect THEN
        v_threw := true;
      ELSE
        RAISE EXCEPTION 'Unexpected error (expected %): %', v_case.expect, SQLERRM;
      END IF;
    END;
    IF NOT v_threw THEN
      RAISE EXCEPTION 'Assertion Failed: invalid input accepted (expected error %)', v_case.expect;
    END IF;
  END LOOP;

  -- 4. Anonymous caller rejected
  PERFORM set_config('role', 'anon', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{"role": "anon"}', true);

  v_threw := false;
  BEGIN
    PERFORM public.register_donor_profile('Anon User', NULL, NULL, 1, true);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%permission denied%' OR SQLERRM LIKE '%Unauthorized%' THEN
      v_threw := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error for anon: %', SQLERRM;
    END IF;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: anonymous registration was permitted.';
  END IF;

  -- 5. B cannot see A's profiles, cannot update them
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);

  SELECT count(*) INTO v_count FROM public.donor_profiles WHERE id IN (v_p1, v_p2);
  IF v_count != 0 THEN
    RAISE EXCEPTION 'Assertion Failed: RLS breach, B can see A profiles (%).', v_count;
  END IF;

  v_threw := false;
  BEGIN
    PERFORM public.update_donor_profile(v_p1, 'Hacked Name', '+919999999999');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Administrative privileges required%' THEN
      v_threw := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error: %', SQLERRM;
    END IF;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: non-owner updated another profile.';
  END IF;

  -- B cannot deactivate A's profile
  v_threw := false;
  BEGIN
    PERFORM public.deactivate_donor_profile(v_p1);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%not found or unauthorized%' THEN
      v_threw := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error: %', SQLERRM;
    END IF;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: non-owner deactivated another profile.';
  END IF;

  -- 6. update_donor_profile is ADMIN ONLY: an owner can no longer change the phone (or name) through it
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  v_threw := false;
  BEGIN
    PERFORM public.update_donor_profile(v_p1, 'Ahmed Updated', '+919876543299');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Administrative privileges required%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: an owner changed profile data through update_donor_profile.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.donor_profiles WHERE id = v_p1 AND full_name = 'Ahmed' AND phone_number = '+919876543210') THEN
    RAISE EXCEPTION 'Assertion Failed: the refused owner update changed the profile anyway.';
  END IF;

  -- the admin can still use it (kept for the admin stage): update + validation
  PERFORM set_config('role', 'postgres', true);
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin_id, 'Test Admin 02') ON CONFLICT (user_id) DO NOTHING;
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id, 'role', 'authenticated')::text, true);

  v_res := public.update_donor_profile(v_p1, 'Ahmed Updated', '+919876543299');
  IF (v_res->>'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: admin update failed.';
  END IF;

  v_threw := false;
  BEGIN
    PERFORM public.update_donor_profile(v_p1, 'Valid Name', '1234');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Invalid phone number format%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: invalid phone accepted on update.';
  END IF;

  -- anonymous callers have no EXECUTE at all
  PERFORM set_config('role', 'anon', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{"role": "anon"}', true);
  v_threw := false;
  BEGIN
    PERFORM public.update_donor_profile(v_p1, 'Anon Name', '+919999999999');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%permission denied%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error for anon: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: anonymous update_donor_profile was permitted.';
  END IF;

  -- back to the owner for the remaining sections
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  -- 7. Direct writes denied
  v_threw := false;
  BEGIN
    INSERT INTO public.donor_profiles (account_id, full_name, phone_number)
    VALUES (v_a, 'Direct Insert', '+919876543211');
  EXCEPTION WHEN OTHERS THEN
    v_threw := true;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: direct INSERT on donor_profiles was permitted.';
  END IF;

  v_threw := false;
  BEGIN
    UPDATE public.donor_profiles SET full_name = 'Direct Update' WHERE id = v_p1;
  EXCEPTION WHEN OTHERS THEN
    v_threw := true;
  END;
  IF NOT v_threw THEN
    RAISE EXCEPTION 'Assertion Failed: direct UPDATE on donor_profiles was permitted.';
  END IF;

  -- 8. Deactivating profile 1 must not touch profile 2
  v_res := public.deactivate_donor_profile(v_p1);
  IF (v_res->>'success')::boolean IS NOT TRUE OR v_res->>'status' != 'DEACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: unpaid profile should deactivate immediately, got %', v_res;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.donor_profiles WHERE id = v_p1 AND is_active = false) THEN
    RAISE EXCEPTION 'Assertion Failed: profile 1 not deactivated.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.donor_profiles WHERE id = v_p2 AND is_active = true) THEN
    RAISE EXCEPTION 'Assertion Failed: profile 2 was deactivated by profile 1 deactivation.';
  END IF;

  -- 9. Reactivate profile 1
  v_res := public.reactivate_donor_profile(v_p1);
  IF (v_res->>'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: reactivation failed, got %', v_res;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.donor_profiles
    WHERE id = v_p1 AND is_active = true AND deactivated_from_cycle IS NULL
  ) THEN
    RAISE EXCEPTION 'Assertion Failed: profile 1 not reactivated cleanly.';
  END IF;

  RAISE NOTICE 'Test Suite 02: Donor profiles, registration and isolation checks PASSED.';
END;
$$;

ROLLBACK;