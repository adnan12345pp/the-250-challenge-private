-- Test Suite 11: public stats, admin summary/lists, bulk actions, notifications, reminders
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

-- Hidden = permission denied OR zero rows
CREATE FUNCTION public._t_expect_hidden(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_n int;
BEGIN
  BEGIN
    EXECUTE 'SELECT count(*) FROM (' || p_sql || ') q' INTO v_n;
  EXCEPTION WHEN insufficient_privilege THEN
    RETURN;
  END;
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'Assertion Failed: RLS breach, [%] returned % rows.', p_sql, v_n;
  END IF;
END;
$$;

-- Scalar comparison (first column of first row, as text)
CREATE FUNCTION public._t_expect_eq(p_sql text, p_expected text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  EXECUTE p_sql INTO v;
  IF v IS DISTINCT FROM p_expected THEN
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', p_sql, p_expected, v;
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

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-cccc-4ccc-cccc-cccccccccccc';
  v_d uuid := 'dddddddd-dddd-4ddd-dddd-dddddddddddd';
  v_e uuid := 'eeeeeeee-eeee-4eee-eeee-eeeeeeeeeeee';
  v_rand uuid := 'deadbeef-dead-4bee-adbe-efdeadbeef00';
  v_cycle text := public.current_cycle_id();
  v_prev text;
  v_a1 uuid; v_a2 uuid; v_b1 uuid; v_c1 uuid; v_d1 uuid;
  v_a1c uuid; v_a2c uuid; v_b1c uuid; v_b1c2 uuid; v_c1c uuid;
  v_vp uuid;
  v_e1 uuid; v_e1c uuid; v_vp_e uuid;
  v_res jsonb;
  v_stats jsonb;
  v_term text;
  v_n int;
  v_expected_all int;
  v_notif_a uuid;
  v_read1 timestamptz;
  v_read2 timestamptz;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a11@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b11@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c11@alathariya.org', 'authenticated', 'authenticated'),
    (v_d, 'd11@alathariya.org', 'authenticated', 'authenticated'),
    (v_e, 'e11@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  INSERT INTO public.campaign_info (key) VALUES ('main_campaign') ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture: 5 profiles, 15 shares =====
  PERFORM public._t_as(v_a);
  v_a1 := (public.register_donor_profile('Amina Khan', 'Mr Hameed', '+919876543211', 2, true)->>'profile_id')::uuid;
  v_a2 := (public.register_donor_profile('Zaid Khan', NULL, '+919876543212', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_b1 := (public.register_donor_profile('Bilal Ahmed', NULL, '+919876543213', 3, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_c);
  v_c1 := (public.register_donor_profile('Chand Pasha', NULL, '+919876543214', 4, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_d);
  v_d1 := (public.register_donor_profile('Dawood Sheikh', NULL, '+919876543215', 5, true)->>'profile_id')::uuid;

  -- ===== Public stats before init (fallback to ACTIVE commitments), callable by anon =====
  PERFORM public._t_as(NULL, 'anon');
  v_stats := public.get_public_campaign_stats();
  IF (v_stats->>'shares_taken')::int <> 15 OR (v_stats->>'shares_remaining')::int <> 3985
     OR (v_stats->>'total_participants')::int <> 5 OR (v_stats->>'max_shares')::int <> 4000
     OR (v_stats->>'shares_paid')::int <> 0 THEN
    RAISE EXCEPTION 'Assertion Failed: pre-init stats wrong: %', v_stats;
  END IF;
  PERFORM public._t_stats_ok('before init');
  PERFORM public._t_as(v_b);
  PERFORM public.get_public_campaign_stats();

  -- ===== Init cycle, then claims =====
  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(v_a);
  v_a1c := (public.submit_payment_claim(v_a1, v_cycle, 'UPI', 'TXNA1000001')->>'claim_id')::uuid;
  v_a2c := (public.submit_payment_claim(v_a2, v_cycle, 'UPI', 'TXNA2000001')->>'claim_id')::uuid;
  PERFORM public._t_as(v_b);
  v_b1c := (public.submit_payment_claim(v_b1, v_cycle, 'UPI', 'TXNB1000001')->>'claim_id')::uuid;
  PERFORM public._t_as(v_c);
  v_c1c := (public.submit_payment_claim(v_c1, v_cycle, 'UPI', 'TXNC1000001')->>'claim_id')::uuid;

  -- ===== Access control on every admin RPC (before any admin mutation) =====
  -- Anonymous: permission denied. Non-admin authenticated: Unauthorized.
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public.admin_dashboard_summary()', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_profiles(NULL, NULL, 10, 0)', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, NULL, NULL, 10, 0)', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_history(NULL, 10, 0)', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_verify_claims(ARRAY[%L]::uuid[], NULL)', v_b1c), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_reject_claims(ARRAY[%L]::uuid[], %L)', v_b1c, 'some valid reason'), '%permission denied%');
  PERFORM public._t_expect_error('SELECT public.admin_send_notification(''ALL'', NULL, ''T'', ''B'')', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.admin_send_reminders(%L, ARRAY[%L]::uuid[])', v_cycle, v_b1), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.mark_notification_read(%L)', v_rand), '%permission denied%');
  PERFORM public._t_expect_hidden('SELECT 1 FROM public.notifications');

  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error('SELECT public.admin_dashboard_summary()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_profiles(NULL, NULL, 10, 0)', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, NULL, NULL, 10, 0)', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_history(NULL, 10, 0)', 'Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_verify_claims(ARRAY[%L]::uuid[], NULL)', v_b1c), 'Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.bulk_reject_claims(ARRAY[%L]::uuid[], %L)', v_b1c, 'some valid reason'), 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT public.admin_send_notification(''ALL'', NULL, ''T'', ''B'')', 'Unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.admin_send_reminders(%L, ARRAY[%L]::uuid[])', v_cycle, v_b1), 'Unauthorized%');

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_b1c), 'PENDING');
  PERFORM public._t_expect_count('SELECT 1 FROM public.notifications WHERE kind <> ''ANNOUNCEMENT''', 0);

  -- ===== Single verify / reject / reverse create the right notifications =====
  PERFORM public._t_as(v_admin);
  v_vp := (public.verify_payment_claim(v_c1c)->>'verified_payment_id')::uuid;
  PERFORM public.reverse_verified_payment(v_vp, 'Reversal for stats test data');
  PERFORM public.reject_payment_claim(v_a2c, 'Receipt did not match bank statement');

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L AND donor_profile_id = %L AND kind = ''PAYMENT_VERIFIED''', v_c, v_c1), 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_c), 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L AND donor_profile_id = %L AND kind = ''PAYMENT_REJECTED'' AND body LIKE ''%%Receipt did not match bank statement%%''', v_a, v_a2), 1);

  -- ===== bulk_verify: skips non-PENDING ids, de-duplicates, drops NULLs =====
  PERFORM public._t_as(v_admin);
  v_res := public.bulk_verify_claims(ARRAY[v_a1c, v_a2c, v_c1c, v_rand, v_a1c, NULL]::uuid[], 'bulk test');
  IF (v_res->>'requested')::int <> 4 OR (v_res->>'succeeded')::int <> 1 OR (v_res->>'skipped')::int <> 3
     OR NOT (v_res->'skipped_ids' @> to_jsonb(ARRAY[v_a2c, v_c1c, v_rand]::uuid[]))
     OR v_res->'skipped_ids' @> to_jsonb(ARRAY[v_a1c]::uuid[]) THEN
    RAISE EXCEPTION 'Assertion Failed: bulk_verify_claims result wrong: %', v_res;
  END IF;

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_a1c), 'VERIFIED');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_a2c), 'REJECTED');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_c1c), 'REVERSED');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L AND kind = ''PAYMENT_VERIFIED''', v_a), 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.notifications WHERE kind = ''PAYMENT_VERIFIED''', 2);

  -- ===== bulk_reject: valid reason, then too-short reason skips everything =====
  PERFORM public._t_as(v_admin);
  v_res := public.bulk_reject_claims(ARRAY[v_b1c, v_a1c, v_rand]::uuid[], 'Amount not found in bank statement');
  IF (v_res->>'requested')::int <> 3 OR (v_res->>'succeeded')::int <> 1 OR (v_res->>'skipped')::int <> 2
     OR NOT (v_res->'skipped_ids' @> to_jsonb(ARRAY[v_a1c, v_rand]::uuid[])) THEN
    RAISE EXCEPTION 'Assertion Failed: bulk_reject_claims result wrong: %', v_res;
  END IF;

  PERFORM public._t_as(v_b);
  v_b1c2 := (public.submit_payment_claim(v_b1, v_cycle, 'UPI', 'TXNB1000002')->>'claim_id')::uuid;

  PERFORM public._t_as(v_admin);
  v_res := public.bulk_reject_claims(ARRAY[v_b1c2]::uuid[], 'no');
  IF (v_res->>'requested')::int <> 1 OR (v_res->>'succeeded')::int <> 0 OR (v_res->>'skipped')::int <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: bulk_reject_claims with short reason should skip all: %', v_res;
  END IF;

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_b1c), 'REJECTED');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_b1c2), 'PENDING');
  PERFORM public._t_expect_eq(format('SELECT status FROM public.payment_claims WHERE id = %L', v_a1c), 'VERIFIED');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L AND kind = ''PAYMENT_REJECTED''', v_b), 1);

  -- Final claim states: A1 VERIFIED, A2 REJECTED, B1 PENDING, C1 REVERSED (counts as NOT_PAID), D1 no claim.

  -- ===== admin_dashboard_summary: hand-calculated =====
  -- pledged 2+1+3+4+5 = 15; realized 2 * 250 = 500.00 (C1 reversed); shares paid = 2 (A1 only)
  PERFORM public._t_as(v_admin);
  v_res := public.admin_dashboard_summary();
  IF (v_res->>'pledged_shares')::int <> 15 OR (v_res->>'realized_income')::numeric <> 500
     OR (v_res->>'shares_paid_this_cycle')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: admin_dashboard_summary wrong: %', v_res;
  END IF;

  PERFORM public._t_as(NULL, 'service_role');
  v_res := public.admin_dashboard_summary();
  IF (v_res->>'pledged_shares')::int <> 15 THEN
    RAISE EXCEPTION 'Assertion Failed: service_role summary wrong: %', v_res;
  END IF;
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, NULL, 10, 0)', 5);

  -- ===== Public stats after init: snapshot based, no personal data =====
  PERFORM public._t_as(NULL, 'anon');
  v_stats := public.get_public_campaign_stats();
  IF (v_stats->>'shares_taken')::int <> 15 OR (v_stats->>'shares_remaining')::int <> 3985
     OR (v_stats->>'total_participants')::int <> 5
     -- paid = A1 only (2 shares, VERIFIED). B1 is PENDING (3 shares), A2 rejected, C1 reversed: none of them count
     OR (v_stats->>'shares_paid')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: post-init stats wrong: %', v_stats;
  END IF;
  PERFORM public._t_stats_ok('after init');
  PERFORM public._t_expect_eq(
    'SELECT string_agg(k, '','' ORDER BY k COLLATE "C") FROM jsonb_object_keys(public.get_public_campaign_stats()) k',
    'max_shares,shares_paid,shares_remaining,shares_taken,target_monthly_amount,total_participants,trust_name');
  FOREACH v_term IN ARRAY ARRAY['amina', 'khan', 'zaid', 'bilal', 'chand', 'dawood', 'hameed', '987654',
                                v_a1::text, v_a2::text, v_b1::text, v_c1::text, v_d1::text,
                                v_a::text, v_b::text, v_c::text, v_d::text]
  LOOP
    IF position(v_term IN lower(v_stats::text)) > 0 THEN
      RAISE EXCEPTION 'Assertion Failed: public stats leaked personal data (%): %', v_term, v_stats;
    END IF;
  END LOOP;

  -- Unpaid deactivation (D1) takes effect now; verified deactivation (A1) is only scheduled.
  PERFORM public._t_as(v_d);
  PERFORM public.deactivate_donor_profile(v_d1);
  PERFORM public._t_as(v_a);
  PERFORM public.deactivate_donor_profile(v_a1);

  -- shares_taken follows the capacity helper (not the immutable snapshot): D1's 5 shares are free at once (unpaid
  -- deactivation), A1's 2 shares still hold capacity this month (verified: effective next month). So taken = 15 - 5 = 10,
  -- participants drop to 4 (D1 inactive), taken + remaining = 4000 and paid (A1's 2) is not above taken.
  PERFORM public._t_as(NULL, 'anon');
  v_stats := public.get_public_campaign_stats();
  IF (v_stats->>'shares_taken')::int <> 10 OR (v_stats->>'shares_remaining')::int <> 3990
     OR (v_stats->>'total_participants')::int <> 4 OR (v_stats->>'shares_paid')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: stats after deactivation wrong: %', v_stats;
  END IF;
  PERFORM public._t_stats_ok('unpaid and verified deactivation');

  -- A PENDING claim blocks the deactivation (B1 is PENDING): nothing moves.
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.deactivate_donor_profile(%L)', v_b1), '%Deactivation blocked: a payment claim is awaiting admin verification.%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_eq('SELECT public.get_public_campaign_stats()->>''shares_taken''', '10');
  PERFORM public._t_stats_ok('pending blocks deactivation');

  -- Reactivating D1 holds its 5 shares again (taken 15), deactivating it again frees them again (taken 10).
  PERFORM public._t_as(v_d);
  PERFORM public.reactivate_donor_profile(v_d1);
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_eq('SELECT public.get_public_campaign_stats()->>''shares_taken''', '15');
  PERFORM public._t_expect_eq('SELECT public.get_public_campaign_stats()->>''total_participants''', '5');
  PERFORM public._t_stats_ok('reactivated');
  PERFORM public._t_as(v_d);
  PERFORM public.deactivate_donor_profile(v_d1);
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_eq('SELECT public.get_public_campaign_stats()->>''shares_taken''', '10');
  PERFORM public._t_stats_ok('deactivated again');
  -- Pledged drops to 10 (D1's 5 shares gone); realized and paid unchanged.
  PERFORM public._t_as(v_admin);
  v_res := public.admin_dashboard_summary();
  IF (v_res->>'pledged_shares')::int <> 10 OR (v_res->>'realized_income')::numeric <> 500
     OR (v_res->>'shares_paid_this_cycle')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: summary after deactivation wrong: %', v_res;
  END IF;

  -- ===== admin_list_profiles =====
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, NULL, 50, 0)', 5);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(''KHAN'', NULL, 50, 0)', 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(''hAmEeD'', NULL, 50, 0)', 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(''%'', NULL, 50, 0)', 0);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, ''ACTIVE'', 50, 0)', 3);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, ''DEACTIVATION_SCHEDULED'', 50, 0)', 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, ''DEACTIVATED'', 50, 0)', 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, NULL, 2, 0)', 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_profiles(NULL, NULL, 2, 4)', 1);
  PERFORM public._t_expect_eq(format('SELECT shares::text || status FROM public.admin_list_profiles(NULL, NULL, 50, 0) WHERE profile_id = %L', v_a1), '2DEACTIVATION_SCHEDULED');
  PERFORM public._t_expect_eq(format('SELECT shares::text || status FROM public.admin_list_profiles(NULL, NULL, 50, 0) WHERE profile_id = %L', v_d1), '5DEACTIVATED');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_profiles(NULL, ''BOGUS'', 10, 0)', '%Invalid status%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_profiles(NULL, NULL, 0, 0)', '%Limit%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_profiles(NULL, NULL, 10, -1)', '%Offset%');

  -- ===== admin_list_payments =====
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.admin_list_payments(%L, NULL, NULL, 50, 0)', v_cycle), 5);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0)', 5);
  PERFORM public._t_expect_eq(format('SELECT payment_status FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_a1), 'VERIFIED');
  PERFORM public._t_expect_eq(format('SELECT payment_status FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_a2), 'REJECTED');
  PERFORM public._t_expect_eq(format('SELECT payment_status FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_b1), 'PENDING');
  PERFORM public._t_expect_eq(format('SELECT payment_status FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_c1), 'NOT_PAID');
  PERFORM public._t_expect_eq(format('SELECT payment_status FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_d1), 'NOT_PAID');
  PERFORM public._t_expect_eq(format('SELECT latest_claim_id::text FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_b1), v_b1c2::text);
  PERFORM public._t_expect_eq(format('SELECT reference_no FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_b1), 'TXNB1000002');
  PERFORM public._t_expect_eq(format('SELECT latest_claim_id::text FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_c1), v_c1c::text);
  PERFORM public._t_expect_eq(format('SELECT COALESCE(latest_claim_id::text, ''none'') FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_d1), 'none');
  PERFORM public._t_expect_eq(format('SELECT shares::text || ''/'' || expected_amount::text FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_a1), '2/500.00');
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_payments(NULL, ''PENDING'', NULL, 50, 0)', 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_payments(NULL, ''NOT_PAID'', NULL, 50, 0)', 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_payments(NULL, NULL, ''zAiD'', 50, 0)', 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_payments(NULL, NULL, ''hameed'', 50, 0)', 1);
  PERFORM public._t_expect_eq('SELECT string_agg(full_name, '','') FROM public.admin_list_payments(NULL, NULL, NULL, 2, 2)', 'Chand Pasha,Dawood Sheikh');
  PERFORM public._t_expect_eq('SELECT string_agg(full_name, '','') FROM public.admin_list_payments(NULL, NULL, NULL, 2, 4)', 'Zaid Khan');
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_list_payments(''2099-01'', NULL, NULL, 50, 0)', 0);
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(''bad'', NULL, NULL, 10, 0)', '%Invalid cycle%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, ''REVERSED'', NULL, 10, 0)', '%Invalid status%');

  -- ===== admin_payment_history: all claims, incl. REVERSED =====
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_payment_history(NULL, 50, 0)', 5);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_payment_history(NULL, 50, 0) WHERE status = ''REVERSED''', 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_payment_history(NULL, 50, 0) WHERE status = ''REJECTED''', 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_payment_history(''BILAL'', 50, 0)', 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_payment_history(NULL, 2, 0)', 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.admin_payment_history(NULL, 2, 4)', 1);

  -- ===== Notification visibility and write lockdown =====
  PERFORM public._t_as(NULL, 'postgres');
  SELECT id INTO v_notif_a FROM public.notifications WHERE account_id = v_a AND kind = 'PAYMENT_REJECTED';

  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_a), 0);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE id = %L', v_notif_a), 0);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_b), 1);
  PERFORM public._t_expect_error(
    format('INSERT INTO public.notifications (account_id, kind, title, body) VALUES (%L, ''REMINDER'', ''x'', ''y'')', v_b), '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.notifications SET read_at = now()', '%permission denied%');
  PERFORM public._t_expect_error('DELETE FROM public.notifications', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.mark_notification_read(%L)', v_notif_a), '%not found or unauthorized%');

  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_a), 2);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id <> %L', v_a), 0);

  PERFORM public.mark_notification_read(v_notif_a);
  PERFORM public._t_as(NULL, 'postgres');
  SELECT read_at INTO v_read1 FROM public.notifications WHERE id = v_notif_a;
  IF v_read1 IS NULL THEN
    RAISE EXCEPTION 'Assertion Failed: mark_notification_read did not set read_at.';
  END IF;
  PERFORM public._t_as(v_a);
  PERFORM public.mark_notification_read(v_notif_a);
  PERFORM public._t_as(NULL, 'postgres');
  SELECT read_at INTO v_read2 FROM public.notifications WHERE id = v_notif_a;
  IF v_read2 IS DISTINCT FROM v_read1 THEN
    RAISE EXCEPTION 'Assertion Failed: second mark_notification_read changed read_at.';
  END IF;

  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id IN (%L, %L, %L)', v_a, v_b, v_c), 4);

  -- ===== admin_send_notification =====
  PERFORM public._t_as(NULL, 'postgres');
  SELECT count(DISTINCT account_id) INTO v_expected_all FROM public.donor_profiles WHERE account_id IS NOT NULL;

  PERFORM public._t_as(v_admin);
  v_n := public.admin_send_notification('ALL', NULL, 'Campaign update', 'Thank you for your support.');
  IF v_n <> v_expected_all OR v_n < 4 THEN
    RAISE EXCEPTION 'Assertion Failed: ALL announcement returned %, expected % (one per account)', v_n, v_expected_all;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  -- Account A owns two profiles but gets exactly one row; announcements carry no profile id
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L AND kind = ''ANNOUNCEMENT'' AND title = ''Campaign update'' AND donor_profile_id IS NULL', v_a), 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L AND kind = ''ANNOUNCEMENT'' AND title = ''Campaign update''', v_d), 1);

  PERFORM public._t_as(v_admin);
  v_n := public.admin_send_notification('SELECTED', ARRAY[v_a1, v_a2, v_rand]::uuid[], 'Selected note', 'Hello selected.');
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: SELECTED announcement for two profiles of one account returned %, expected 1', v_n;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count('SELECT 1 FROM public.notifications WHERE title = ''Selected note''', 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE title = ''Selected note'' AND account_id = %L', v_a), 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.audit_logs WHERE action = ''ADMIN_SEND_NOTIFICATION''', 2);

  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error('SELECT public.admin_send_notification(''EVERYONE'', NULL, ''T'', ''B'')', '%Invalid audience%');
  PERFORM public._t_expect_error('SELECT public.admin_send_notification(''SELECTED'', NULL, ''T'', ''B'')', '%Profile IDs are required%');
  PERFORM public._t_expect_error('SELECT public.admin_send_notification(''ALL'', NULL, '' '', ''B'')', '%Title is required%');
  PERFORM public._t_expect_error('SELECT public.admin_send_notification(''ALL'', NULL, ''T'', '''')', '%Body is required%');

  -- ===== admin_send_reminders: only NOT_PAID / REJECTED are reminded =====
  -- D1 is deactivated (unpaid, inactive, still has snapshot + account): skipped as DEACTIVATED.
  PERFORM public._t_as(v_admin);
  v_res := public.admin_send_reminders(v_cycle, ARRAY[v_d1]::uuid[]);
  IF (v_res->>'reminded')::int <> 0 OR (v_res->>'skipped')::int <> 1
     OR v_res->'skipped_details'->0->>'reason' <> 'DEACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: deactivated profile should be skipped as DEACTIVATED: %', v_res;
  END IF;

  -- D1 loses its account link to exercise the NO_ACCOUNT skip.
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.donor_profiles SET account_id = NULL WHERE id = v_d1;

  PERFORM public._t_as(v_admin);
  v_res := public.admin_send_reminders(v_cycle, ARRAY[v_a1, v_b1, v_a2, v_c1, v_d1, v_rand]::uuid[]);
  IF (v_res->>'requested')::int <> 6 OR (v_res->>'reminded')::int <> 2 OR (v_res->>'skipped')::int <> 4 THEN
    RAISE EXCEPTION 'Assertion Failed: admin_send_reminders counts wrong: %', v_res;
  END IF;
  IF NOT (v_res->'skipped_details' @> jsonb_build_array(
            jsonb_build_object('profile_id', v_a1, 'reason', 'CLAIM_VERIFIED'),
            jsonb_build_object('profile_id', v_b1, 'reason', 'CLAIM_PENDING'),
            jsonb_build_object('profile_id', v_d1, 'reason', 'NO_ACCOUNT'),
            jsonb_build_object('profile_id', v_rand, 'reason', 'NOT_FOUND'))) THEN
    RAISE EXCEPTION 'Assertion Failed: admin_send_reminders skipped_details wrong: %', v_res;
  END IF;

  PERFORM public._t_as(NULL, 'postgres');
  -- Reminded: A2 (REJECTED) and C1 (reversed = NOT_PAID)
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE kind = ''REMINDER'' AND donor_profile_id = %L AND account_id = %L', v_a2, v_a), 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE kind = ''REMINDER'' AND donor_profile_id = %L AND account_id = %L', v_c1, v_c), 1);
  -- Skipped: A1 (verified), B1 (pending), D1 (no account)
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE kind = ''REMINDER'' AND donor_profile_id IN (%L, %L, %L)', v_a1, v_b1, v_d1), 0);
  PERFORM public._t_expect_count('SELECT 1 FROM public.notifications WHERE kind = ''REMINDER''', 2);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.reminder_logs WHERE cycle_id = %L AND reminder_type = ''ADMIN_MANUAL'' AND channel = ''WEB_PUSH'' AND delivery_status = ''ACCEPTED_BY_SERVICE'' AND donor_profile_id IN (%L, %L)', v_cycle, v_a2, v_c1), 2);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.reminder_logs WHERE donor_profile_id IN (%L, %L, %L)', v_a1, v_b1, v_d1), 0);

  -- Only-verified request reminds nobody and reports the reason
  PERFORM public._t_as(v_admin);
  v_res := public.admin_send_reminders(v_cycle, ARRAY[v_a1]::uuid[]);
  IF (v_res->>'reminded')::int <> 0 OR (v_res->>'skipped')::int <> 1
     OR v_res->'skipped_details'->0->>'reason' <> 'CLAIM_VERIFIED' THEN
    RAISE EXCEPTION 'Assertion Failed: verified-only reminder result wrong: %', v_res;
  END IF;

  -- Active profile with a deactivation scheduled for a LATER cycle and NOT_PAID is still reminded.
  -- (C1: reversed payment = NOT_PAID; deactivated_from_cycle set to next cycle.)
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.donor_profiles SET deactivated_from_cycle = public.next_cycle_id() WHERE id = v_c1;
  PERFORM public._t_as(v_admin);
  v_res := public.admin_send_reminders(v_cycle, ARRAY[v_c1]::uuid[]);
  IF (v_res->>'reminded')::int <> 1 OR (v_res->>'skipped')::int <> 0 THEN
    RAISE EXCEPTION 'Assertion Failed: active profile with deactivation scheduled for next cycle should still be reminded: %', v_res;
  END IF;

  -- A cycle where the profile has no snapshot
  PERFORM public._t_as(NULL, 'postgres');
  v_prev := to_char(date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata') - interval '1 month', 'YYYY-MM');
  INSERT INTO public.campaign_cycles (id, cycle_label, start_date, end_date, due_date)
  VALUES (v_prev, 'Previous test cycle',
          to_date(v_prev || '-01', 'YYYY-MM-DD'),
          (to_date(v_prev || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date,
          (to_date(v_prev || '-01', 'YYYY-MM-DD') + interval '9 days')::date)
  ON CONFLICT (id) DO NOTHING;
  PERFORM public._t_as(v_admin);
  v_res := public.admin_send_reminders(v_prev, ARRAY[v_a2]::uuid[]);
  IF (v_res->>'reminded')::int <> 0 OR v_res->'skipped_details'->0->>'reason' <> 'NO_SNAPSHOT' THEN
    RAISE EXCEPTION 'Assertion Failed: NO_SNAPSHOT reminder result wrong: %', v_res;
  END IF;

  PERFORM public._t_expect_error('SELECT public.admin_send_reminders(''bad'', ARRAY[]::uuid[])', '%Invalid cycle%');
  PERFORM public._t_expect_error('SELECT public.admin_send_reminders(''2001-01'', ARRAY[]::uuid[])', '%does not exist%');
  PERFORM public._t_expect_error(format('SELECT public.admin_send_reminders(%L, NULL)', v_cycle), '%Profile IDs are required%');

  -- ===== commitments.status is now ACTIVE / ENDED only =====
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_error(format('UPDATE public.commitments SET status = ''SCHEDULED'' WHERE donor_profile_id = %L', v_d1), '%commitments_status_check%');
  PERFORM public._t_expect_error(format('UPDATE public.commitments SET status = ''DEACTIVATED'' WHERE donor_profile_id = %L', v_d1), '%commitments_status_check%');
  UPDATE public.commitments SET status = 'ENDED' WHERE donor_profile_id = v_d1;

  -- ===== shares_paid: only VERIFIED counts, with the EFFECTIVE shares; a reversal removes it =====
  -- Profile E registers 4 shares (snapshot 4), then lowers to 2 before any claim (an adjustment row: effective 2).
  PERFORM public._t_as(v_e);
  v_e1 := (public.register_donor_profile('Esha Verma', NULL, '+919876543219', 4, true)->>'profile_id')::uuid;
  PERFORM public.request_share_change(v_e1, 2);
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_eq('SELECT (public.get_public_campaign_stats()->>''shares_paid'')', '2');   -- registered, nothing paid yet

  PERFORM public._t_as(v_e);
  v_e1c := (public.submit_payment_claim(v_e1, v_cycle, 'UPI', 'TXNE1000001')->>'claim_id')::uuid;
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_eq('SELECT (public.get_public_campaign_stats()->>''shares_paid'')', '2');   -- PENDING does not count

  PERFORM public._t_as(v_admin);
  v_vp_e := (public.verify_payment_claim(v_e1c)->>'verified_payment_id')::uuid;
  PERFORM public._t_as(NULL, 'anon');
  -- 2 (A1) + 2 (E, effective after the adjustment) = 4; counting the snapshot would give 6
  PERFORM public._t_expect_eq('SELECT (public.get_public_campaign_stats()->>''shares_paid'')', '4');
  PERFORM public._t_as(v_e);
  PERFORM public._t_expect_eq('SELECT (public.get_public_campaign_stats()->>''shares_paid'')', '4');  -- signed-in donors see the same figure

  PERFORM public._t_as(v_admin);
  PERFORM public.reverse_verified_payment(v_vp_e, 'Reversal for the paid shares test');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_eq('SELECT (public.get_public_campaign_stats()->>''shares_paid'')', '2');   -- reversal removes it again
  v_stats := public.get_public_campaign_stats();
  IF (v_stats->>'shares_paid')::int > (v_stats->>'shares_taken')::int THEN
    RAISE EXCEPTION 'Assertion Failed: more shares paid than taken: %', v_stats;
  END IF;
  PERFORM public._t_stats_ok('after the paid shares test');

  RAISE NOTICE 'Test Suite 11: admin stats, lists, bulk actions, notifications and reminders PASSED.';
END;
$$;

ROLLBACK;
