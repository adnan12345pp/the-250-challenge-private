-- Test Suite 09 (part B setup): COMMITTED data for the last-share race.
-- Run only by scripts/race-last-share.ps1 on a freshly reset local DB. Do NOT add to run_all_tests.sql.
-- Creates users X, R1, R2 and registers X with 3990 shares (10 shares left).
--
-- The race itself is synchronised by a database barrier (advisory lock key 424242):
-- scripts/race-last-share.ps1 holds pg_advisory_lock(424242) in a controller session,
-- racers R1/R2 block on pg_advisory_lock_shared(424242), and are released together.
-- This file therefore requires that nothing holds or waits on that key.
BEGIN;

INSERT INTO auth.users (id, email, role, aud) VALUES
  ('a0000000-0000-4000-8000-000000000001', 'race_x@alathariya.org', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000002', 'race_r1@alathariya.org', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000003', 'race_r2@alathariya.org', 'authenticated', 'authenticated')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

DO $$
DECLARE
  v_x uuid := 'a0000000-0000-4000-8000-000000000001';
BEGIN
  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND objid = 424242) THEN
    RAISE EXCEPTION 'Precondition failed: advisory lock 424242 (race barrier) is held or awaited by a stale session.';
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_x::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_x, 'role', 'authenticated')::text, true);

  PERFORM public.register_donor_profile('Race Filler X', NULL, NULL, 3990, true);

  PERFORM set_config('role', 'postgres', true);
  IF public.allocated_shares() <> 3990 THEN
    RAISE EXCEPTION 'Race setup failed: expected 3990 allocated shares, got %', public.allocated_shares();
  END IF;
  RAISE NOTICE 'Race setup complete: 3990 shares allocated, 10 left.';
END;
$$;

COMMIT;
