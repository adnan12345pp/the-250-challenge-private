-- Test Suite 15 (part B setup): COMMITTED data for the ensure_current_cycle race.
-- Run only by scripts/race-ensure-cycle.ps1 on a freshly reset local DB. Do NOT add to run_all_tests.sql.
-- Registers three profiles (2 + 1 + 3 shares) and leaves the CURRENT CYCLE UNINITIALIZED.
--
-- The race itself is synchronised by a database barrier (advisory lock key 424242), exactly like
-- scripts/race-last-share.ps1. This file requires that nothing holds or waits on that key.
BEGIN;

INSERT INTO auth.users (id, email, role, aud) VALUES
  ('b0000000-0000-4000-8000-000000000001', 'race_cycle_a@alathariya.org', 'authenticated', 'authenticated'),
  ('b0000000-0000-4000-8000-000000000002', 'race_cycle_b@alathariya.org', 'authenticated', 'authenticated')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

DO $$
DECLARE
  v_a uuid := 'b0000000-0000-4000-8000-000000000001';
  v_b uuid := 'b0000000-0000-4000-8000-000000000002';
BEGIN
  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = public.current_cycle_id()) THEN
    RAISE EXCEPTION 'Precondition failed: the current cycle already exists. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND objid = 424242) THEN
    RAISE EXCEPTION 'Precondition failed: advisory lock 424242 (race barrier) is held or awaited by a stale session.';
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  PERFORM public.register_donor_profile('Race Cycle A1', NULL, NULL, 2, true);
  PERFORM public.register_donor_profile('Race Cycle A2', NULL, NULL, 1, true);

  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
  PERFORM public.register_donor_profile('Race Cycle B1', NULL, NULL, 3, true);

  PERFORM set_config('role', 'postgres', true);
  IF public.allocated_shares() <> 6 THEN
    RAISE EXCEPTION 'Race setup failed: expected 6 allocated shares, got %', public.allocated_shares();
  END IF;
  RAISE NOTICE 'Race setup complete: 3 profiles, 6 shares, current cycle not initialized.';
END;
$$;

COMMIT;
