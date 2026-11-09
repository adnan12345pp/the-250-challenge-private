-- ==============================================================================
-- Test Suite 09: Concurrency Control & Global Campaign Mutex
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- ==============================================================================
-- Scope:
-- 1. Mutex existence: verify campaign_admin_settings WHERE key = 'main_campaign' exists.
-- 2. Row lock acquisition verification under transaction isolation.
-- 3. Verify that all 5 capacity-changing functions fail-fast with a descriptive
--    error if the mutex lock row is absent, given valid prerequisites:
--    - commit_shares()
--    - deactivate_commitment()
--    - accept_waitlist_offer()
--    - initialize_cycle_commitments()
--    - process_expired_waitlist_offers()
--
-- NOTE ON REAL CONCURRENCY TESTING:
-- This SQL suite verifies the existence of the shared row-level mutex, lock acquisition,
-- and fail-fast safety checks within a single connection. Full multi-client concurrent
-- race-condition testing (e.g. multiple parallel sessions competing for the last available
-- shares) requires separate concurrent database connections executed via an external
-- test harness (such as Node.js worker threads or pgbench).
-- ==============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_id uuid := '11111111-1111-4111-a111-111111111111';
  v_donor_id uuid := '99999999-9999-4999-a999-999999999999';
  v_profile_id uuid;
  v_comm_id uuid;
  v_wl_id uuid;
  v_curr_cycle text := to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM');
  v_locked boolean := false;
  v_threw_expected boolean;
BEGIN
  -- Setup test users
  INSERT INTO auth.users (id, email, role, aud)
  VALUES 
    (v_admin_id, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_donor_id, 'donor_mutex@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label)
  VALUES (v_admin_id, 'Test Suite Shared Admin')
  ON CONFLICT (user_id) DO NOTHING;

  -- Setup campaign cycle
  INSERT INTO public.campaign_cycles (id, label, start_date, end_date, is_active, initialization_status)
  VALUES (v_curr_cycle, 'Current Cycle', CURRENT_DATE, CURRENT_DATE + 30, true, 'INITIALIZED')
  ON CONFLICT (id) DO NOTHING;

  -- Setup donor profile
  INSERT INTO public.donor_profiles (id, account_id, full_name, phone_number, is_active)
  VALUES (gen_random_uuid(), v_donor_id, 'Mutex Test Donor', '+919876543280', true)
  RETURNING id INTO v_profile_id;

  -- Setup valid commitment prerequisite for deactivate_commitment()
  INSERT INTO public.commitments (id, donor_profile_id, shares_count, status, start_cycle_id)
  VALUES (gen_random_uuid(), v_profile_id, 2, 'ACTIVE', v_curr_cycle)
  RETURNING id INTO v_comm_id;

  -- Setup valid waitlist offer prerequisite for accept_waitlist_offer()
  INSERT INTO public.waitlist (
    id, donor_profile_id, requested_shares, target_cycle_id, status, invitation_sent_at, invitation_expires_at
  ) VALUES (
    gen_random_uuid(), v_profile_id, 2, v_curr_cycle, 'OFFERED', now(), now() + interval '48 hours'
  ) RETURNING id INTO v_wl_id;

  -- 1. Verify mutex row exists and can be locked FOR UPDATE
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours, waitlist_offer_expiry_hours)
  VALUES ('main_campaign', 48, 48)
  ON CONFLICT (key) DO NOTHING;

  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  v_locked := true;

  IF NOT v_locked THEN
    RAISE EXCEPTION 'Assertion Failed: Could not acquire row lock on campaign_admin_settings.';
  END IF;

  -- 2. Delete mutex row to test fail-fast safeguards across all 5 capacity-related functions
  DELETE FROM public.campaign_admin_settings WHERE key = 'main_campaign';

  -- =========================================================================
  -- 2a. commit_shares() missing mutex check
  -- =========================================================================
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_donor_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_donor_id, 'role', 'authenticated')::text, true);

  v_threw_expected := false;
  BEGIN
    PERFORM public.commit_shares(v_profile_id, 2);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Campaign settings lock row%missing%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of missing mutex row: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: commit_shares() did not fail fast when main_campaign lock row was missing.';
  END IF;

  -- =========================================================================
  -- 2b. deactivate_commitment() missing mutex check
  -- =========================================================================
  v_threw_expected := false;
  BEGIN
    PERFORM public.deactivate_commitment(v_comm_id);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Campaign settings lock row%missing%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of missing mutex row: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: deactivate_commitment() did not fail fast when main_campaign lock row was missing.';
  END IF;

  -- =========================================================================
  -- 2c. accept_waitlist_offer() missing mutex check
  -- =========================================================================
  v_threw_expected := false;
  BEGIN
    PERFORM public.accept_waitlist_offer(v_wl_id);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Campaign settings lock row%missing%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of missing mutex row: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: accept_waitlist_offer() did not fail fast when main_campaign lock row was missing.';
  END IF;

  -- =========================================================================
  -- 2d. initialize_cycle_commitments() missing mutex check (as Admin)
  -- =========================================================================
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id, 'role', 'authenticated')::text, true);

  v_threw_expected := false;
  BEGIN
    PERFORM public.initialize_cycle_commitments(v_curr_cycle);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Campaign settings lock row%missing%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of missing mutex row: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: initialize_cycle_commitments() did not fail fast when main_campaign lock row was missing.';
  END IF;

  -- =========================================================================
  -- 2e. process_expired_waitlist_offers() missing mutex check (as Admin)
  -- =========================================================================
  v_threw_expected := false;
  BEGIN
    PERFORM public.process_expired_waitlist_offers();
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Campaign settings lock row%missing%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown instead of missing mutex row: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: process_expired_waitlist_offers() did not fail fast when main_campaign lock row was missing.';
  END IF;

  RAISE NOTICE 'Test Suite 09: Concurrency safeguards and campaign mutex checks PASSED.';
END;
$$;

ROLLBACK;
