-- Test Suite 20: rejection and reversal reasons for the donor (payment_claims.rejection_reason, the status_reason
-- keys of get_my_current_status), the backfill rule, and the admin read RPCs returning the new column.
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

-- The donor's view of one profile: payment_status / status_reason / kind, for assertions
CREATE FUNCTION public._t_view(p_profile uuid)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE s jsonb;
BEGIN
  s := public.get_my_current_status(p_profile);
  RETURN (s->>'payment_status') || '|' || COALESCE(s->>'status_reason', '<none>') || '|' || COALESCE(s->>'status_reason_kind', '<none>');
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-2020-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-2020-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-2020-4bbb-bbbb-bbbbbbbbbbbb';
  v_cycle text := public.current_cycle_id();
  v_pa uuid; v_pb uuid; v_pc uuid;
  v_c1 uuid; v_c2 uuid; v_c3 uuid; v_c4 uuid; v_cb uuid;
  v_vp uuid;
  v_long text := repeat('x', 1000);
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin20@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a20@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b20@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 20') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== 0. The backfill rule (_rejection_reason_from_notes), which the migration used on existing rows =====
  PERFORM public._t_expect_eq('SELECT COALESCE(public._rejection_reason_from_notes(NULL), ''<null>'')', '<null>');
  PERFORM public._t_expect_eq('SELECT COALESCE(public._rejection_reason_from_notes(''   ''), ''<null>'')', '<null>');
  -- reason stored alone (the claim had no notes)
  PERFORM public._t_expect_eq('SELECT public._rejection_reason_from_notes(''Amount does not match'')', 'Amount does not match');
  PERFORM public._t_expect_eq('SELECT public._rejection_reason_from_notes(''  padded reason  '')', 'padded reason');
  -- notes + reason (the claim had notes)
  PERFORM public._t_expect_eq('SELECT public._rejection_reason_from_notes(E''paid late\nRejection: UTR not found'')', 'UTR not found');
  PERFORM public._t_expect_eq('SELECT public._rejection_reason_from_notes(E''\nRejection: only the reason'')', 'only the reason');
  -- a reason that itself has two lines is kept whole
  PERFORM public._t_expect_eq('SELECT public._rejection_reason_from_notes(E''n\nRejection: line one\nline two'')', E'line one\nline two');
  -- an empty reason after the marker gives NULL
  PERFORM public._t_expect_eq('SELECT COALESCE(public._rejection_reason_from_notes(E''\nRejection:   ''), ''<null>'')', '<null>');
  -- longer than 1000 characters is cut to 1000
  PERFORM public._t_expect_eq(format('SELECT length(public._rejection_reason_from_notes(%L))::text', v_long || 'yyyy'), '1000');
  -- the helper is internal: no client can call it
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT public._rejection_reason_from_notes(''x'')', '%permission denied%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public._rejection_reason_from_notes(''x'')', '%permission denied%');

  -- ===== Fixture: PA and PC belong to A, PB to B; the month is started =====
  PERFORM public._t_as(v_a);
  v_pa := (public.register_donor_profile('Donor A', NULL, '+919876542001', 1, true)->>'profile_id')::uuid;
  v_pc := (public.register_donor_profile('Donor C', NULL, '+919876542001', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_pb := (public.register_donor_profile('Donor B', NULL, '+919876542002', 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  -- ===== 1. No claim yet: no reason =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'NOT_PAID|<none>|<none>');

  -- ===== 2. Rejected: the owner sees the reason; nobody else does =====
  v_c1 := (public.submit_payment_claim(v_pa, v_cycle, 'UPI', '700000000001')->>'claim_id')::uuid;
  -- all claims of this transaction share one now(): give them the distinct times real claims have
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET created_at = now() - interval '4 hours' WHERE id = v_c1;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'PENDING|<none>|<none>');
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_c1, '  Amount does not match the statement  ');

  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'REJECTED|Amount does not match the statement|REJECTED');
  -- another login cannot read this profile's status at all
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public._t_view(%L)', v_pa), '%Profile not found or unauthorized%');
  -- B's own profile has no reason, and A's second profile has none either
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pb), 'NOT_PAID|<none>|<none>');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pc), 'NOT_PAID|<none>|<none>');
  -- donors have no privilege on payment_claims, so the column is not readable directly either
  PERFORM public._t_expect_error('SELECT rejection_reason FROM public.payment_claims', '%permission denied%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT public.get_my_current_status(NULL)', '%permission denied%');

  -- the column holds the trimmed reason; the notes keep their old format (reason alone, no notes on the claim)
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT rejection_reason FROM public.payment_claims WHERE id = %L', v_c1), 'Amount does not match the statement');
  PERFORM public._t_expect_eq(format('SELECT notes FROM public.payment_claims WHERE id = %L', v_c1), 'Amount does not match the statement');

  -- ===== 3. A claim with notes, rejected through bulk_reject_claims: the column gets the reason only =====
  PERFORM public._t_as(v_b);
  v_cb := (public.submit_payment_claim(v_pb, v_cycle, 'UPI', '700000000002', NULL, 'paid late')->>'claim_id')::uuid;
  PERFORM public._t_as(v_admin);
  IF (public.bulk_reject_claims(ARRAY[v_cb], 'UTR not found')->>'succeeded')::int <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: bulk reject should succeed';
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT rejection_reason FROM public.payment_claims WHERE id = %L', v_cb), 'UTR not found');
  PERFORM public._t_expect_eq(format('SELECT replace(notes, E''\n'', ''|'') FROM public.payment_claims WHERE id = %L', v_cb), 'paid late|Rejection: UTR not found');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pb), 'REJECTED|UTR not found|REJECTED');

  -- ===== 4. Pending, verified: no reason (it no longer applies) =====
  PERFORM public._t_as(v_a);
  v_c2 := (public.submit_payment_claim(v_pa, v_cycle, 'UPI', '700000000003')->>'claim_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET created_at = now() - interval '3 hours' WHERE id = v_c2;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'PENDING|<none>|<none>');
  PERFORM public._t_as(v_admin);
  v_vp := (public.verify_payment_claim(v_c2, NULL)->>'verified_payment_id')::uuid;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'VERIFIED|<none>|<none>');

  -- ===== 5. Reversed: status reads NOT_PAID, the reason is the reversal reason, kind REVERSED =====
  PERFORM public._t_as(v_admin);
  PERFORM public.reverse_verified_payment(v_vp, 'Not found in the statement');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'NOT_PAID|Not found in the statement|REVERSED');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public._t_view(%L)', v_pa), '%Profile not found or unauthorized%');

  -- ===== 6. A new claim after the reversal: pending again, no reason =====
  PERFORM public._t_as(v_a);
  v_c3 := (public.submit_payment_claim(v_pa, v_cycle, 'UPI', '700000000004')->>'claim_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET created_at = now() - interval '2 hours' WHERE id = v_c3;
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'PENDING|<none>|<none>');
  -- ... and when that one is rejected, the new rejection reason replaces the reversal reason
  PERFORM public._t_as(v_admin);
  PERFORM public.reject_payment_claim(v_c3, 'Second claim also not matched');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_eq(format('SELECT public._t_view(%L)', v_pa), 'REJECTED|Second claim also not matched|REJECTED');

  -- ===== 7. The admin read RPCs return the column =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(
    'SELECT rejection_reason FROM public.admin_payment_queue(''REJECTED'', ''donor b'')', 'UTR not found');
  PERFORM public._t_expect_eq(
    'SELECT rejection_reason FROM public.admin_payment_queue(''REJECTED'', ''donor a'')', 'Second claim also not matched');
  PERFORM public._t_expect_eq(
    'SELECT string_agg(COALESCE(rejection_reason, ''<none>''), ''|'' ORDER BY reference_no) FROM public.admin_claim_history(NULL, NULL, NULL, ''70000000'')',
    'Amount does not match the statement|UTR not found|<none>|Second claim also not matched');
  PERFORM public._t_expect_eq(
    format('SELECT reversal_reason FROM public.admin_claim_history(%L, NULL, ''REVERSED'')', v_pa), 'Not found in the statement');

  -- ===== 8. Backfill on a legacy-shaped row: a rejected claim with no column value is filled from its notes =====
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.payment_claims SET rejection_reason = NULL WHERE id = v_cb;
  PERFORM public._t_expect_eq(format('SELECT COALESCE(rejection_reason, ''<null>'') FROM public.payment_claims WHERE id = %L', v_cb), '<null>');
  UPDATE public.payment_claims
  SET rejection_reason = public._rejection_reason_from_notes(notes)
  WHERE status = 'REJECTED' AND rejection_reason IS NULL;
  PERFORM public._t_expect_eq(format('SELECT rejection_reason FROM public.payment_claims WHERE id = %L', v_cb), 'UTR not found');
  -- a row that already has its reason is not touched by the backfill
  PERFORM public._t_expect_eq(format('SELECT rejection_reason FROM public.payment_claims WHERE id = %L', v_c1), 'Amount does not match the statement');

  -- ===== 9. Constraint: the column cannot hold an empty or an over-long reason =====
  PERFORM public._t_expect_error(format('UPDATE public.payment_claims SET rejection_reason = '''' WHERE id = %L', v_c1), '%payment_claims_rejection_reason_length%');
  PERFORM public._t_expect_error(format('UPDATE public.payment_claims SET rejection_reason = %L WHERE id = %L', v_long || 'y', v_c1), '%payment_claims_rejection_reason_length%');

  -- ===== 10. Access to the changed admin RPCs is unchanged =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue()', '%permission denied%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history()', '%permission denied%');
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT * FROM public.admin_payment_queue()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_claim_history()', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT * FROM public._admin_cycle_rows(''2026-11'')', '%permission denied%');
END $$;

ROLLBACK;

DO $$ BEGIN RAISE NOTICE 'Test Suite 20: rejection and reversal reasons for the donor PASSED.'; END $$;
