-- Test Suite 18: one capacity formula (campaign_remaining_shares) for the public shares_remaining and the gates.
-- After a mid-month deactivation whose shares were reused, shares_remaining equals real capacity and is never negative.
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

-- The public figures, read as a guest (anon), like the home screen does
CREATE FUNCTION public._t_pub(p_key text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text; v_prev text := current_user::text;
BEGIN
  PERFORM set_config('role', 'anon', true);
  v := (public.get_public_campaign_stats() ->> p_key);
  PERFORM set_config('role', v_prev, true);
  RETURN v;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1818-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1818-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1818-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-1818-4ccc-cccc-cccccccccccc';
  v_cycle text := public.current_cycle_id();
  v_pf uuid; v_p2 uuid; v_p3 uuid;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin18@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a18@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b18@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c18@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 18') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== 0. The helper is internal: no client can call it =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT public.campaign_remaining_shares(false)', '%permission denied%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public.campaign_remaining_shares(true)', '%permission denied%');

  -- ===== 1. Empty campaign, cycle not initialized: everything is free =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '4000');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(true)::text', '4000');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '4000');

  -- ===== 2. Fixture: F 3000 (A), P2 5 (B), P3 3 (C) = 3008, then the cycle is initialized =====
  PERFORM public._t_as(v_a);
  v_pf := (public.register_donor_profile('Filler F', NULL, NULL, 3000, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_p2 := (public.register_donor_profile('Profile Two', NULL, NULL, 5, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_c);
  v_p3 := (public.register_donor_profile('Profile Three', NULL, NULL, 3, true)->>'profile_id')::uuid;

  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3008');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '992');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '992');

  -- ===== 3. Mid-month deactivation (unpaid: effective now): the figure follows real capacity =====
  PERFORM public._t_as(v_b);
  IF public.deactivate_donor_profile(v_p2)->>'status' <> 'DEACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: P2 should be deactivated now';
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '3003');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '997');
  -- shares_taken is still the month's snapshot (unchanged on purpose)
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3008');

  -- ===== 4. The freed shares are reused: the snapshot total passes 4000, shares_remaining stays 0, never negative =====
  PERFORM public._t_as(v_c);
  PERFORM public.register_donor_profile('Profile Four', NULL, NULL, 997, true);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '4000');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '4005');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '0');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '0');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(true)::text', '0');

  -- the gates agree with the figure
  PERFORM public._t_as(v_c);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Nobody'', NULL, NULL, 1, true)', '%Not enough shares available. Remaining: 0.%');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.reactivate_donor_profile(%L)', v_p2), '%Not enough shares available to reactivate. Needed: 5, remaining: 0.%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 3001)', v_pf), '%All 4,000 shares are already committed%');

  -- ===== 5. Free 10 shares (F 3000 -> 2990, unpaid, applied now): reactivation of P2 (5) now fits =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public.request_share_change(%L, 2990)->>''status''', v_pf), 'APPLIED');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '10');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_eq(format('SELECT public.reactivate_donor_profile(%L)->>''status''', v_p2), 'REACTIVATED');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '3995');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '5');

  -- ===== 6. Next month is tighter than this month: the public figure is the smaller one =====
  -- F has 2990 now and 2995 queued for next month: this month 5 free, next month 0 free
  UPDATE public.commitments SET next_shares_count = 2995 WHERE donor_profile_id = v_pf;
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '5');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(true)::text', '0');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '0');
  -- register: this-month check passes (1 <= 5), the next-month check refuses, with the same numbers
  PERFORM public._t_as(v_c);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Nobody'', NULL, NULL, 1, true)', '%Not enough shares available for next month. Remaining: 0.%');

  -- ===== 7. The figure is never negative, whatever the state =====
  PERFORM public._t_as(NULL, 'postgres');
  IF (SELECT (public.get_public_campaign_stats() ->> 'shares_remaining')::int) < 0 THEN
    RAISE EXCEPTION 'Assertion Failed: shares_remaining is negative';
  END IF;
  -- other stats are untouched
  PERFORM public._t_expect_eq('SELECT public._t_pub(''max_shares'')', '4000');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''total_participants'')', '4');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 18: shared capacity helper and public shares_remaining checks PASSED.'; END $$;
