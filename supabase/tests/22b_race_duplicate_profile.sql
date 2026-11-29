-- Test Suite 22 (part B setup): COMMITTED data for the duplicate family-member race.
-- Run only by scripts/race-duplicate-profile.ps1 on a freshly reset local DB. Do NOT add to run_all_tests.sql.
-- One login (A) with two profiles: 'Race Holder' (no C/o) and 'Race Other' (C/o 'Cousin').
--
-- The race: racer R1 REGISTERS a new profile 'Race Target' / 'Cousin' while racer R2 EDITS 'Race Other' into
-- 'Race Target' / 'Cousin'. Neither can see the other's uncommitted row, so both pass the pre-check in the functions;
-- the unique index uq_donor_profiles_login_person must let exactly one of them win.
--
-- Synchronised by the database barrier (advisory lock key 424242), like 09b_race_last_share.sql. This file requires
-- that nothing holds or waits on that key.
BEGIN;

INSERT INTO auth.users (id, email, role, aud) VALUES
  ('a2200000-0000-4000-8000-000000000001', 'race_dup_a@alathariya.org', 'authenticated', 'authenticated')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

DO $$
DECLARE
  v_a uuid := 'a2200000-0000-4000-8000-000000000001';
BEGIN
  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND objid = 424242) THEN
    RAISE EXCEPTION 'Precondition failed: advisory lock 424242 (race barrier) is held or awaited by a stale session.';
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  PERFORM public.register_donor_profile('Race Holder', NULL, NULL, 1, true);
  PERFORM public.register_donor_profile('Race Other', 'Cousin', NULL, 1, true);

  PERFORM set_config('role', 'postgres', true);
  IF (SELECT count(*) FROM public.donor_profiles WHERE account_id = v_a) <> 2 THEN
    RAISE EXCEPTION 'Race setup failed: expected 2 profiles for the race login';
  END IF;
  RAISE NOTICE 'Race setup complete: login A has 2 profiles.';
END;
$$;

COMMIT;
