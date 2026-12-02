-- Test Suite 25: get_my_payment_history (migration 20261202000002).
-- A donor reads their own payment reports: every member of the login (deactivated included, released excluded),
-- all four statuses, newest first, month and member filters, paging. Never another login's claim, never a UTR,
-- reference, note or payer.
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
  PERFORM set_config('request.jwt.claim.role', p_role, true);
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
    RAISE EXCEPTION 'Assertion Failed: [%] expected %, got %', left(p_sql, 220), p_expected, COALESCE(v, '<null>');
  END IF;
END;
$$;

-- The items of one answer as "name/cycle/status|..." in the order given
CREATE FUNCTION public._t_list(p_history jsonb)
RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg((i->>'full_name') || '/' || (i->>'cycle_id') || '/' || (i->>'status'), '|' ORDER BY n), '<none>')
  FROM jsonb_array_elements(p_history->'items') WITH ORDINALITY AS t(i, n);
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-2525-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-2525-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-2525-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-2525-4ccc-cccc-cccccccccccc';
  v_d uuid := 'dddddddd-2525-4ddd-dddd-dddddddddddd';
  v_cur text := public.current_cycle_id();
  v_p1 text := to_char(to_date(public.current_cycle_id() || '-01', 'YYYY-MM-DD') - interval '1 month', 'YYYY-MM');
  v_p2 text := to_char(to_date(public.current_cycle_id() || '-01', 'YYYY-MM-DD') - interval '2 months', 'YYYY-MM');
  v_a1 uuid; v_a2 uuid; v_a3 uuid; v_a4 uuid; v_b1 uuid; v_c1 uuid;
  v_id uuid; v_vp uuid; v_h jsonb; v_text text;
  v_item jsonb;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin25@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a25@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b25@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c25@alathariya.org', 'authenticated', 'authenticated'),
    (v_d, 'd25@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 25') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cur AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture =====
  PERFORM public._t_as(v_a);
  v_a1 := (public.register_donor_profile('Hist One', NULL, '+919876562501', 2, true)->>'profile_id')::uuid;
  v_a2 := (public.register_donor_profile('Hist Two', 'Father', '+919876562501', 1, true)->>'profile_id')::uuid;
  v_a3 := (public.register_donor_profile('Hist Three', NULL, '+919876562501', 1, true)->>'profile_id')::uuid;
  v_a4 := (public.register_donor_profile('Hist Four', NULL, '+919876562501', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_b1 := (public.register_donor_profile('Other Login', NULL, '+919876562502', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_c);
  v_c1 := (public.register_donor_profile('Released Login', NULL, '+919876562503', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cur);

  -- this month, through the real functions: VERIFIED, REJECTED, REVERSED, PENDING
  PERFORM public._t_as(v_a);
  v_id := (public.submit_payment_claim(v_a1, v_cur, 'UPI', 'H25UTR000001', NULL, 'private note one')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_id, 'admin only note');
  PERFORM public._t_as(v_a);
  v_id := (public.submit_payment_claim(v_a2, v_cur, 'UPI', 'H25UTR000002')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_id, 'Amount does not match');
  PERFORM public._t_as(v_a);
  v_id := (public.submit_payment_claim(v_a3, v_cur, 'UPI', 'H25UTR000003')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  v_vp := (public.verify_payment_claim(v_id, NULL)->>'verified_payment_id')::uuid;
  PERFORM public.reverse_verified_payment(v_vp, 'Entered twice by mistake');
  PERFORM public._t_as(v_a);
  PERFORM public.submit_payment_claim(v_a4, v_cur, 'UPI', 'H25UTR000004');
  PERFORM public._t_as(v_b);
  v_id := (public.submit_payment_claim(v_b1, v_cur, 'UPI', 'H25UTR000005')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_id, NULL);
  PERFORM public._t_as(v_c);
  v_id := (public.submit_payment_claim(v_c1, v_cur, 'UPI', 'H25UTR000006')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_id, NULL);

  -- earlier months, written as the table owner; and distinct report times so the order is fixed
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET created_at = now() - interval '4 hours' WHERE donor_profile_id = v_a1;
  UPDATE public.payment_claims SET created_at = now() - interval '3 hours' WHERE donor_profile_id = v_a2;
  UPDATE public.payment_claims SET created_at = now() - interval '2 hours' WHERE donor_profile_id = v_a3;
  UPDATE public.payment_claims SET created_at = now() - interval '1 hour' WHERE donor_profile_id = v_a4;
  INSERT INTO public.campaign_cycles (id, cycle_label, start_date, end_date, due_date)
  SELECT m, 'Earlier test cycle ' || m, to_date(m || '-01', 'YYYY-MM-DD'),
         (to_date(m || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date,
         (to_date(m || '-01', 'YYYY-MM-DD') + interval '9 days')::date
  FROM unnest(ARRAY[v_p1, v_p2]) m
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.payment_claims (donor_profile_id, cycle_id, commitment_id, claimed_amount, shares_covered, payment_method, reference_no, status, rejection_reason, created_at)
  SELECT x.pid, x.cyc, c.id, 250, 1, 'UPI', x.ref, x.st, x.reason, x.at
  FROM (VALUES
    (v_a1, v_p1, 'H25UTR000007', 'PENDING', NULL::text, timestamptz '2020-01-02 10:00+00'),
    (v_a1, v_p2, 'H25UTR000008', 'REJECTED', 'Not found in the statement', timestamptz '2020-01-02 09:00+00'),
    (v_a3, v_p2, 'H25UTR000009', 'VERIFIED', NULL, timestamptz '2020-01-02 08:00+00'),
    (v_b1, v_p1, 'H25UTR000010', 'PENDING', NULL, timestamptz '2020-01-02 07:00+00')
  ) AS x(pid, cyc, ref, st, reason, at)
  JOIN public.commitments c ON c.donor_profile_id = x.pid;
  INSERT INTO public.verified_payments (claim_id, donor_profile_id, cycle_id, verified_amount, status, verified_by, verified_at)
  SELECT id, donor_profile_id, cycle_id, claimed_amount, 'ACTIVE', v_admin, timestamptz '2020-01-05 12:00+00'
  FROM public.payment_claims WHERE donor_profile_id = v_a3 AND cycle_id = v_p2;

  -- A3 is deactivated (its claim of this month was reversed, so it is unpaid: effective at once)
  PERFORM public._t_as(v_a);
  PERFORM public.deactivate_donor_profile(v_a3);

  -- ===== 1. Own claims only, every member (deactivated included), newest first =====
  v_h := public.get_my_payment_history();
  IF (v_h->>'total')::int <> 7 THEN RAISE EXCEPTION 'Assertion Failed: A should have 7 entries: %', v_h->>'total'; END IF;
  IF public._t_list(v_h) IS DISTINCT FROM
     'Hist Four/' || v_cur || '/PENDING|Hist Three/' || v_cur || '/REVERSED|Hist Two/' || v_cur || '/REJECTED|Hist One/' || v_cur || '/VERIFIED|'
     || 'Hist One/' || v_p1 || '/PENDING|Hist One/' || v_p2 || '/REJECTED|Hist Three/' || v_p2 || '/VERIFIED' THEN
    RAISE EXCEPTION 'Assertion Failed: wrong entries or order: %', public._t_list(v_h);
  END IF;
  IF v_h->'months' IS DISTINCT FROM jsonb_build_array(v_cur, v_p1, v_p2) THEN
    RAISE EXCEPTION 'Assertion Failed: months %', v_h->'months';
  END IF;

  -- ===== 2. All four statuses, with the date and reason only where they belong =====
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_h->'items') LOOP
    IF (v_item->>'status' = 'VERIFIED') <> (v_item->>'verified_at' IS NOT NULL) THEN
      RAISE EXCEPTION 'Assertion Failed: verified date on the wrong entry: %', v_item;
    END IF;
    IF (v_item->>'status' IN ('REJECTED', 'REVERSED')) <> (v_item->>'reason' IS NOT NULL) THEN
      RAISE EXCEPTION 'Assertion Failed: reason on the wrong entry: %', v_item;
    END IF;
  END LOOP;
  PERFORM public._t_expect_eq(
    'SELECT string_agg((i->>''status'') || '':'' || (i->>''reason''), ''|'' ORDER BY i->>''reason'') FROM jsonb_array_elements(public.get_my_payment_history()->''items'') i WHERE i->>''reason'' IS NOT NULL',
    'REJECTED:Amount does not match|REVERSED:Entered twice by mistake|REJECTED:Not found in the statement');
  PERFORM public._t_expect_eq(
    format('SELECT (i->>''amount'')::numeric::text || ''/'' || COALESCE(i->>''care_of'', ''-'') FROM jsonb_array_elements(public.get_my_payment_history(%L, %L)->''items'') i', v_a1, v_cur), '500.00/-');
  PERFORM public._t_expect_eq(format('SELECT i->>''care_of'' FROM jsonb_array_elements(public.get_my_payment_history(%L)->''items'') i', v_a2), 'Father');

  -- ===== 3. Exactly these keys; no UTR, reference, note or admin id anywhere in the answer =====
  SELECT string_agg(k, ',' ORDER BY k COLLATE "C") INTO v_text FROM jsonb_object_keys(v_h) k;
  IF v_text <> 'items,months,total' THEN RAISE EXCEPTION 'Assertion Failed: top keys %', v_text; END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_h->'items') LOOP
    SELECT string_agg(k, ',' ORDER BY k COLLATE "C") INTO v_text FROM jsonb_object_keys(v_item) k;
    IF v_text <> 'amount,care_of,claim_id,cycle_id,full_name,profile_id,reason,status,verified_at' THEN
      RAISE EXCEPTION 'Assertion Failed: item keys %', v_text;
    END IF;
  END LOOP;
  PERFORM public._t_as(NULL, 'postgres');
  SELECT string_agg(payment_ref, '|') INTO v_text FROM public.donor_profiles WHERE account_id = v_a;
  PERFORM public._t_as(v_a);
  IF v_h::text ~ 'H25UTR' OR v_h::text ~ 'private note' OR v_h::text ~ 'admin only note' OR v_h::text ~ v_text OR position(v_admin::text IN v_h::text) > 0 THEN
    RAISE EXCEPTION 'Assertion Failed: the history leaks a UTR, note, reference or admin id: %', v_h;
  END IF;

  -- ===== 4. Month and member filters =====
  v_h := public.get_my_payment_history(NULL, v_p2);
  IF public._t_list(v_h) IS DISTINCT FROM 'Hist One/' || v_p2 || '/REJECTED|Hist Three/' || v_p2 || '/VERIFIED' OR (v_h->>'total')::int <> 2
     OR jsonb_array_length(v_h->'months') <> 3 THEN
    RAISE EXCEPTION 'Assertion Failed: month filter %', v_h;
  END IF;
  v_h := public.get_my_payment_history(v_a2);
  IF public._t_list(v_h) IS DISTINCT FROM 'Hist Two/' || v_cur || '/REJECTED' OR v_h->'months' IS DISTINCT FROM jsonb_build_array(v_cur) THEN
    RAISE EXCEPTION 'Assertion Failed: member filter %', v_h;
  END IF;
  v_h := public.get_my_payment_history(v_a1, v_p1);
  IF public._t_list(v_h) IS DISTINCT FROM 'Hist One/' || v_p1 || '/PENDING' OR (v_h->>'total')::int <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: both filters %', v_h;
  END IF;
  v_h := public.get_my_payment_history(v_a2, v_p2);
  IF (v_h->>'total')::int <> 0 OR v_h->'items' <> '[]'::jsonb THEN RAISE EXCEPTION 'Assertion Failed: empty choice %', v_h; END IF;
  -- blank month means no month filter
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history(NULL, ''  '')->>''total''', '7');

  -- ===== 5. Paging =====
  v_h := public.get_my_payment_history(NULL, NULL, 2, 0);
  IF public._t_list(v_h) IS DISTINCT FROM 'Hist Four/' || v_cur || '/PENDING|Hist Three/' || v_cur || '/REVERSED' OR (v_h->>'total')::int <> 7 THEN
    RAISE EXCEPTION 'Assertion Failed: first page %', v_h;
  END IF;
  v_h := public.get_my_payment_history(NULL, NULL, 2, 6);
  IF public._t_list(v_h) IS DISTINCT FROM 'Hist Three/' || v_p2 || '/VERIFIED' THEN RAISE EXCEPTION 'Assertion Failed: last page %', v_h; END IF;
  PERFORM public._t_expect_eq('SELECT jsonb_array_length(public.get_my_payment_history(NULL, NULL, 100, 7)->''items'')::text', '0');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history(NULL, NULL, 101, 0)', '%Limit must be between 1 and 100%');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history(NULL, NULL, 0, 0)', '%Limit must be between 1 and 100%');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history(NULL, NULL, NULL, 0)', '%Limit must be between 1 and 100%');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history(NULL, NULL, 50, -1)', '%Offset must be 0 or greater%');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history(NULL, ''2026-13'')', '%Invalid cycle ID format%');

  -- ===== 6. Another login never leaks =====
  PERFORM public._t_as(v_b);
  v_h := public.get_my_payment_history();
  IF public._t_list(v_h) IS DISTINCT FROM 'Other Login/' || v_cur || '/VERIFIED|Other Login/' || v_p1 || '/PENDING' THEN
    RAISE EXCEPTION 'Assertion Failed: login B should see only its own: %', public._t_list(v_h);
  END IF;
  IF v_h->'months' IS DISTINCT FROM jsonb_build_array(v_cur, v_p1) THEN RAISE EXCEPTION 'Assertion Failed: B months %', v_h->'months'; END IF;
  PERFORM public._t_expect_eq(format('SELECT public.get_my_payment_history(NULL, %L)->>''total''', v_p2), '0');
  PERFORM public._t_expect_error(format('SELECT public.get_my_payment_history(%L)', v_a1), '%Profile not found or unauthorized%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.get_my_payment_history(%L)', v_b1), '%Profile not found or unauthorized%');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history(gen_random_uuid())', '%Profile not found or unauthorized%');
  -- a login with nothing, and the admin (who owns no profile), see nothing
  PERFORM public._t_as(v_d);
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history()::text', '{"items": [], "total": 0, "months": []}');
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history()->>''total''', '0');

  -- ===== 7. A released or detached profile is no longer yours =====
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.donor_profiles SET account_id = NULL, is_active = false WHERE id = v_a4;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history()->>''total''', '6');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM jsonb_array_elements(public.get_my_payment_history()->''items'') i WHERE i->>''full_name'' = ''Hist Four''', '0');
  PERFORM public._t_expect_error(format('SELECT public.get_my_payment_history(%L)', v_a4), '%Profile not found or unauthorized%');
  -- the real Release login: the old login's token sees nothing
  PERFORM public._t_as(v_c);
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history()->>''total''', '1');
  PERFORM public._t_as(NULL, 'service_role');
  PERFORM public.release_login_core(v_c1, true, v_admin);
  PERFORM public._t_as(v_c);
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history()::text', '{"items": [], "total": 0, "months": []}');
  PERFORM public._t_expect_error(format('SELECT public.get_my_payment_history(%L)', v_c1), '%Profile not found or unauthorized%');

  -- ===== 8. The default page is 50 =====
  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.payment_claims (donor_profile_id, cycle_id, commitment_id, claimed_amount, shares_covered, payment_method, reference_no, status, rejection_reason)
  SELECT v_b1, v_p2, c.id, 250, 1, 'UPI', 'H25BULK' || lpad(n::text, 4, '0'), 'REJECTED', 'Amount does not match'
  FROM public.commitments c, generate_series(1, 55) n WHERE c.donor_profile_id = v_b1;
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_eq('SELECT jsonb_array_length(public.get_my_payment_history()->''items'')::text', '50');
  PERFORM public._t_expect_eq('SELECT public.get_my_payment_history()->>''total''', '57');
  PERFORM public._t_expect_eq('SELECT jsonb_array_length(public.get_my_payment_history(NULL, NULL, 100, 0)->''items'')::text', '57');

  -- ===== 9. Signed-in only =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history()', '%permission denied%');
  PERFORM public._t_as(NULL, 'authenticated');
  PERFORM public._t_expect_error('SELECT public.get_my_payment_history()', 'Unauthorized%');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 25: donor payment history PASSED.'; END $$;
