-- Test Suite 18: one capacity formula (campaign_remaining_shares) for the public shares_remaining and the gates.
-- After a mid-month deactivation whose shares were reused, shares_remaining equals real capacity and is never negative,
-- and shares_taken = 4000 - shares_remaining in every state (migration 20261201000002): unpaid deactivation frees now,
-- verified-then-deactivated still holds, reactivation, PENDING blocking deactivation, a released verified profile.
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

-- The invariant of the public figures, in every state: taken + remaining = max_shares, nothing negative, paid never
-- above taken, and no more participants than shares taken (each active profile holds at least one share).
CREATE FUNCTION public._t_stats_ok(p_label text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE s jsonb := public.get_public_campaign_stats();
BEGIN
  IF (s->>'shares_taken')::int + (s->>'shares_remaining')::int <> (s->>'max_shares')::int THEN
    RAISE EXCEPTION 'Invariant failed (%): taken + remaining <> max: %', p_label, s;
  END IF;
  IF (s->>'shares_taken')::int < 0 OR (s->>'shares_remaining')::int < 0 OR (s->>'shares_paid')::int < 0 OR (s->>'total_participants')::int < 0 THEN
    RAISE EXCEPTION 'Invariant failed (%): negative figure: %', p_label, s;
  END IF;
  IF (s->>'shares_paid')::int > (s->>'shares_taken')::int THEN
    RAISE EXCEPTION 'Invariant failed (%): paid > taken: %', p_label, s;
  END IF;
  IF (s->>'total_participants')::int > (s->>'shares_taken')::int THEN
    RAISE EXCEPTION 'Invariant failed (%): participants > taken: %', p_label, s;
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
  v_cl3 uuid;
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
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '0');
  PERFORM public._t_stats_ok('empty');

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
  PERFORM public._t_stats_ok('initialized');

  -- ===== 3. Mid-month deactivation (unpaid: effective now): taken AND remaining follow real capacity =====
  PERFORM public._t_as(v_b);
  IF public.deactivate_donor_profile(v_p2)->>'status' <> 'DEACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: P2 should be deactivated now';
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '3003');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '997');
  -- shares_taken follows the same helper (not the month's snapshot, which still holds the deactivated 5 shares):
  -- taken + remaining = 4000, and the participants are the two profiles left (F and P3)
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3003');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''total_participants'')', '2');
  PERFORM public._t_stats_ok('unpaid deactivation');

  -- ===== 4. The freed shares are reused: taken is exactly 4000, remaining 0, never negative =====
  PERFORM public._t_as(v_c);
  PERFORM public.register_donor_profile('Profile Four', NULL, NULL, 997, true);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '4000');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '4000');
  PERFORM public._t_stats_ok('reused');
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
  -- reactivation: P2's 5 shares are held again, taken follows (3990 after the unpaid change, 3995 now)
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3995');
  PERFORM public._t_stats_ok('reactivated');

  -- ===== 6. Next month is tighter than this month: the public figure is the smaller one =====
  -- F has 2990 now and 2995 queued for next month: this month 5 free, next month 0 free
  UPDATE public.commitments SET next_shares_count = 2995 WHERE donor_profile_id = v_pf;
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(false)::text', '5');
  PERFORM public._t_expect_eq('SELECT public.campaign_remaining_shares(true)::text', '0');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '0');
  -- the queued increase already reduced the public remaining figure, so taken follows it (taken + remaining = 4000)
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '4000');
  PERFORM public._t_stats_ok('next month tighter');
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
  PERFORM public._t_stats_ok('end of section 7');

  -- ===== 8. Verified this month, then deactivated: effective NEXT month, so the shares still hold capacity now =====
  -- (clear the queued change of section 6 first: this month 3995 taken, 5 free)
  UPDATE public.commitments SET next_shares_count = NULL WHERE donor_profile_id = v_pf;
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3995');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_paid'')', '0');
  PERFORM public._t_as(v_c);
  v_cl3 := (public.submit_payment_claim(v_p3, v_cycle, 'UPI', '900000000018')->>'claim_id')::uuid;
  -- a PENDING claim blocks the deactivation: nothing moves
  PERFORM public._t_expect_error(format('SELECT public.deactivate_donor_profile(%L)', v_p3), '%Deactivation blocked: a payment claim is awaiting admin verification.%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3995');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_paid'')', '0');
  PERFORM public._t_stats_ok('pending blocks deactivation');
  -- verified: paid = P3's 3 shares
  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_cl3, NULL);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_paid'')', '3');
  PERFORM public._t_stats_ok('verified');
  -- now the deactivation is only SCHEDULED: P3 stays active this month, its shares are still taken and still paid
  PERFORM public._t_as(v_c);
  IF public.deactivate_donor_profile(v_p3)->>'status' <> 'SCHEDULED' THEN
    RAISE EXCEPTION 'Assertion Failed: verified P3 should only be scheduled for deactivation';
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3995');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '5');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_paid'')', '3');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''total_participants'')', '4');
  PERFORM public._t_stats_ok('verified then deactivated');

  -- ===== 9. A verified profile that no longer holds capacity (login released with the override) leaves taken AND paid =====
  UPDATE public.donor_profiles SET is_active = false WHERE id = v_p3;
  UPDATE public.commitments SET status = 'ENDED' WHERE donor_profile_id = v_p3;
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_taken'')', '3992');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_remaining'')', '8');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''shares_paid'')', '0');
  PERFORM public._t_expect_eq('SELECT public._t_pub(''total_participants'')', '3');
  PERFORM public._t_stats_ok('verified profile released');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 18: shared capacity helper and public shares_remaining checks PASSED.'; END $$;
