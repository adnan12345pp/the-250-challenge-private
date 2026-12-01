-- Test Suite 23: get_my_current_status.earlier_pending_cycle (migration 20261201000001).
-- The oldest earlier month in which THIS profile's claim is still PENDING, else null. Only that profile's own claims,
-- only for its owner; verified / rejected / reversed claims and the current month's claim never count.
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
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', left(p_sql, 200), p_expected, COALESCE(v, '<null>');
  END IF;
END;
$$;

-- The donor's view: earlier_pending_cycle of one profile, or <none>
CREATE FUNCTION public._t_early(p_profile uuid)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE s jsonb;
BEGIN
  s := public.get_my_current_status(p_profile);
  RETURN COALESCE(s->>'earlier_pending_cycle', '<none>');
END;
$$;

-- A claim of any cycle for a profile (fixture, written as the table owner)
CREATE FUNCTION public._t_claim(p_profile uuid, p_cycle text, p_status text, p_ref text)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v_id uuid;
BEGIN
  INSERT INTO public.payment_claims (donor_profile_id, cycle_id, commitment_id, claimed_amount, shares_covered, payment_method, reference_no, status)
  SELECT p_profile, p_cycle, c.id, 250.00, 1, 'UPI', p_ref, p_status
  FROM public.commitments c WHERE c.donor_profile_id = p_profile
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-2323-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-2323-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-2323-4bbb-bbbb-bbbbbbbbbbbb';
  v_cycle text := public.current_cycle_id();
  v_p1 text := to_char(to_date(v_cycle || '-01', 'YYYY-MM-DD') - interval '1 month', 'YYYY-MM');
  v_p2 text := to_char(to_date(v_cycle || '-01', 'YYYY-MM-DD') - interval '2 months', 'YYYY-MM');
  v_p3 text := to_char(to_date(v_cycle || '-01', 'YYYY-MM-DD') - interval '3 months', 'YYYY-MM');
  v_pa uuid; v_pb uuid; v_pc uuid; v_pd uuid; v_pe uuid; v_pf uuid; v_pg uuid; v_ph uuid; v_px uuid; v_py uuid;
  v_ce uuid; v_cd uuid;
  v_keys text;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin23@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a23@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b23@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 23') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture: login A has eight profiles, login B has two; the earlier months exist as cycles =====
  PERFORM public._t_as(v_a);
  v_pa := (public.register_donor_profile('Donor A1', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_pb := (public.register_donor_profile('Donor A2', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_pc := (public.register_donor_profile('Donor A3', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_pd := (public.register_donor_profile('Donor A4', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_pe := (public.register_donor_profile('Donor A5', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_pf := (public.register_donor_profile('Donor A6', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_pg := (public.register_donor_profile('Donor A7', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  v_ph := (public.register_donor_profile('Donor A8', NULL, '+919876552301', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_px := (public.register_donor_profile('Donor B1', NULL, '+919876552302', 1, true)->>'profile_id')::uuid;
  v_py := (public.register_donor_profile('Donor B2', NULL, '+919876552302', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.campaign_cycles (id, cycle_label, start_date, end_date, due_date)
  SELECT m, 'Earlier test cycle ' || m, to_date(m || '-01', 'YYYY-MM-DD'),
         (to_date(m || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date,
         (to_date(m || '-01', 'YYYY-MM-DD') + interval '9 days')::date
  FROM unnest(ARRAY[v_p1, v_p2, v_p3]) m
  ON CONFLICT (id) DO NOTHING;

  -- ===== 1. Nothing earlier: no notice =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pa), '<none>');

  -- ===== 2. One earlier PENDING claim: that month =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_claim(v_pa, v_p1, 'PENDING', 'EARLY000001');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pa), v_p1);
  -- the current month is untouched by it: still not paid, and the donor can still pay this month
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''payment_status''', v_pa), 'NOT_PAID');
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''can_pay''', v_pa), 'true');
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''cycle_id''', v_pa), v_cycle);

  -- ===== 3. Several earlier PENDING months: the oldest is named =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_claim(v_pb, v_p1, 'PENDING', 'EARLY000002');
  PERFORM public._t_claim(v_pb, v_p3, 'PENDING', 'EARLY000003');
  PERFORM public._t_claim(v_pb, v_p2, 'PENDING', 'EARLY000004');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pb), v_p3);

  -- ===== 4. Earlier VERIFIED, REJECTED, REVERSED: no notice =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_claim(v_pc, v_p1, 'VERIFIED', 'EARLY000005');
  PERFORM public._t_claim(v_pd, v_p1, 'REJECTED', 'EARLY000006');
  PERFORM public._t_claim(v_pd, v_p2, 'REVERSED', 'EARLY000007');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pc), '<none>');
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pd), '<none>');

  -- ===== 5. A pending claim that is later verified or rejected stops showing =====
  PERFORM public._t_as(NULL, 'postgres');
  v_ce := public._t_claim(v_pe, v_p1, 'PENDING', 'EARLY000008');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pe), v_p1);
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET status = 'VERIFIED' WHERE id = v_ce;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pe), '<none>');
  -- rejected through the real admin RPC (a new profile, so the one-active-claim index is not in the way)
  PERFORM public._t_as(NULL, 'postgres');
  v_cd := public._t_claim(v_ph, v_p2, 'PENDING', 'EARLY000009');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_ph), v_p2);
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_cd, 'Not found in the statement');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_ph), '<none>');

  -- ===== 6. The CURRENT month's claim is never "earlier" =====
  PERFORM public._t_expect_eq(
    format('SELECT public.get_my_current_status(%L)->>''payment_status''', v_pf), 'NOT_PAID');
  PERFORM public.submit_payment_claim(v_pf, v_cycle, 'UPI', '800000000001');
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''payment_status''', v_pf), 'PENDING');
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pf), '<none>');
  -- earlier pending AND this month pending: both are reported, each in its own key
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_claim(v_pf, v_p1, 'PENDING', 'EARLY000010');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pf), v_p1);
  PERFORM public._t_expect_eq(format('SELECT public.get_my_current_status(%L)->>''payment_status''', v_pf), 'PENDING');

  -- ===== 7. A deactivated profile still reports it (the claim is still being checked) =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_claim(v_pg, v_p1, 'PENDING', 'EARLY000011');
  UPDATE public.donor_profiles SET is_active = false, deactivated_from_cycle = v_cycle WHERE id = v_pg;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pg), v_p1);

  -- ===== 8. Other profiles and other logins never leak =====
  -- a sibling profile of the same login with no earlier claim of its own shows nothing (PA, PB, PE... have some)
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_claim(v_px, v_p2, 'PENDING', 'EARLY000012');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_px), v_p2);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_py), '<none>');
  -- A cannot read B's profile at all, and B cannot read A's
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public._t_early(%L)', v_px), '%Profile not found or unauthorized%');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public._t_early(%L)', v_pa), '%Profile not found or unauthorized%');
  -- A's profiles do not pick up B's claim: A's PC (no earlier pending) is still empty
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_early(%L)', v_pc), '<none>');

  -- ===== 9. The result keeps its shape: the old 14 keys and the new one =====
  SELECT string_agg(k, ',' ORDER BY k COLLATE "C") INTO v_keys
  FROM jsonb_object_keys(public.get_my_current_status(v_pa)) k;
  IF v_keys IS DISTINCT FROM 'can_pay,care_of,cycle_id,deactivated_from_cycle,earlier_pending_cycle,expected_amount,full_name,is_active,next_shares,payment_ref,payment_status,profile_id,shares,status_reason,status_reason_kind' THEN
    RAISE EXCEPTION 'Assertion Failed: status keys changed: %', v_keys;
  END IF;
  -- the key is present (null) even when there is nothing earlier
  PERFORM public._t_expect_eq(format('SELECT (public.get_my_current_status(%L) ? ''earlier_pending_cycle'')::text', v_pc), 'true');
  PERFORM public._t_expect_eq(format('SELECT jsonb_typeof(public.get_my_current_status(%L)->''earlier_pending_cycle'')', v_pc), 'null');

  -- ===== 10. Access is unchanged =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public.get_my_current_status(NULL)', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_pa), '%permission denied%');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 23: earlier-month pending notice in the donor status PASSED.'; END $$;
