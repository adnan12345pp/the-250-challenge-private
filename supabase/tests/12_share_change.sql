-- Test Suite 12: share changes (current-month adjustments, next-month queue), effective amounts,
-- next-month capacity guard on register/reactivate, UPI-only payment instructions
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

-- "shares_count/next_shares_count/adjustment rows" for a profile (run as postgres)
CREATE FUNCTION public._t_state(p uuid)
RETURNS text LANGUAGE sql AS $$
  SELECT c.shares_count::text || '/' || COALESCE(c.next_shares_count::text, 'null') || '/' ||
         (SELECT count(*) FROM public.cycle_share_adjustments a WHERE a.donor_profile_id = p)::text
  FROM public.commitments c
  WHERE c.donor_profile_id = p AND c.status = 'ACTIVE';
$$;

-- "shares/expected_amount/next_shares" as the donor sees it (run as that donor)
CREATE FUNCTION public._t_status(p uuid)
RETURNS text LANGUAGE sql AS $$
  SELECT (j->>'shares') || '/' || ((j->>'expected_amount')::numeric)::text || '/' || COALESCE(j->>'next_shares', 'null')
  FROM (SELECT public.get_my_current_status(p) AS j) q;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1212-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1212-4bbb-bbbb-bbbbbbbbbbbb';
  v_i uuid := 'cccccccc-1212-4ccc-cccc-cccccccccccc';
  v_f uuid := 'dddddddd-1212-4ddd-dddd-dddddddddddd';
  v_n uuid := 'eeeeeeee-1212-4eee-eeee-eeeeeeeeeeee';
  v_cycle text := public.current_cycle_id();
  v_next text := public.next_cycle_id();
  v_pa uuid; v_pb uuid; v_pi uuid; v_pf uuid; v_pn uuid;
  v_claim uuid;
  v_res jsonb;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a12@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b12@alathariya.org', 'authenticated', 'authenticated'),
    (v_i, 'i12@alathariya.org', 'authenticated', 'authenticated'),
    (v_f, 'f12@alathariya.org', 'authenticated', 'authenticated'),
    (v_n, 'n12@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  INSERT INTO public.campaign_info (key) VALUES ('main_campaign') ON CONFLICT (key) DO NOTHING;

  INSERT INTO public.payment_instructions (key, bank_account_name, bank_account_no, bank_ifsc, upi_id, upi_qr_url)
  VALUES ('main_campaign', 'Test Placeholder', '0000001234567890', 'SBIN0001234', 'placeholder@upi', 'https://placehold.co/300x300/png')
  ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = v_cycle AND initialization_status = 'INITIALIZED') THEN
    RAISE EXCEPTION 'Precondition failed: current cycle is already initialized. Run supabase db reset first.';
  END IF;

  -- ===== Fixture: PA 2, PB 2, PI 1, PF 3992 (total 3997) =====
  PERFORM public._t_as(v_a);
  v_pa := (public.register_donor_profile('Profile A', NULL, NULL, 2, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_pb := (public.register_donor_profile('Profile B', NULL, NULL, 2, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_i);
  v_pi := (public.register_donor_profile('Profile I', NULL, NULL, 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_f);
  v_pf := (public.register_donor_profile('Filler F', NULL, NULL, 3992, true)->>'profile_id')::uuid;

  -- ===== 1. Before init: errors, then queued change applied at init =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 3)', v_pa), '%is not initialized yet%');
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 0)', v_pa), '%Shares count must be between 1 and 4,000%');
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 4001)', v_pa), '%Shares count must be between 1 and 4,000%');
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, NULL)', v_pa), '%Shares count must be between 1 and 4,000%');

  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.commitments SET next_shares_count = 3 WHERE donor_profile_id = v_pi;
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pi), '1/3/0');

  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pi), '3/null/0');
  PERFORM public._t_expect_eq(format('SELECT committed_shares::text || ''/'' || expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_pi), '3/750.00');
  PERFORM public._t_expect_eq(format('SELECT committed_shares::text || ''/'' || expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_pa), '2/500.00');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '3999');

  -- ===== 2. Unpaid, cycle initialized: PA 2 -> 3 is applied now =====
  PERFORM public._t_as(v_a);
  v_res := public.request_share_change(v_pa, 3);
  IF v_res->>'status' <> 'APPLIED' OR v_res->>'effective_cycle' <> v_cycle
     OR (v_res->>'shares_now')::int <> 3 OR v_res->>'shares_next' IS NOT NULL THEN
    RAISE EXCEPTION 'Assertion Failed: PA 2->3 result wrong: %', v_res;
  END IF;
  PERFORM public._t_expect_eq(format('SELECT public._t_status(%L)', v_pa), '3/750.00/null');

  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pa), '3/null/1');
  -- Snapshot is untouched
  PERFORM public._t_expect_eq(format('SELECT committed_shares::text || ''/'' || expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_pa), '2/500.00');
  PERFORM public._t_expect_eq(format('SELECT previous_shares::text || ''>'' || new_shares::text || ''/'' || adjusted_amount::text FROM public.cycle_share_adjustments WHERE donor_profile_id = %L', v_pa), '2>3/750.00');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '4000');

  -- ===== 3. PB claims, then asks for 1: queued for next month =====
  PERFORM public._t_as(v_b);
  v_claim := (public.submit_payment_claim(v_pb, v_cycle, 'UPI', 'TXN12PB0001')->>'claim_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT claimed_amount::text FROM public.payment_claims WHERE id = %L', v_claim), '500.00');

  PERFORM public._t_as(v_b);
  v_res := public.request_share_change(v_pb, 1);
  IF v_res->>'status' <> 'SCHEDULED' OR v_res->>'effective_cycle' <> v_next
     OR (v_res->>'shares_now')::int <> 2 OR (v_res->>'shares_next')::int <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: PB claim-then-change result wrong: %', v_res;
  END IF;
  PERFORM public._t_expect_eq(format('SELECT public._t_status(%L)', v_pb), '2/500.00/1');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pb), '2/1/0');

  -- ===== 4. Capacity chain on PA (campaign full at 4000) =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 4)', v_pa),
    '%All 4,000 shares are already committed. Increase is not possible right now.%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pa), '3/null/1');

  -- Decrease is allowed when full
  PERFORM public._t_as(v_a);
  v_res := public.request_share_change(v_pa, 2);
  IF v_res->>'status' <> 'APPLIED' OR (v_res->>'shares_now')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: PA 3->2 result wrong: %', v_res;
  END IF;
  -- Latest adjustment wins (2 -> 3 -> 2 inside one transaction)
  PERFORM public._t_expect_eq(format('SELECT public._t_status(%L)', v_pa), '2/500.00/null');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pa), '2/null/2');

  -- Remaining 1: increase by 2 rejected, nothing changed
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 4)', v_pa),
    '%Not enough shares available. Remaining: 1.%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pa), '2/null/2');

  -- Increase by 1 accepted
  PERFORM public._t_as(v_a);
  v_res := public.request_share_change(v_pa, 3);
  IF v_res->>'status' <> 'APPLIED' OR (v_res->>'shares_now')::int <> 3 THEN
    RAISE EXCEPTION 'Assertion Failed: PA 2->3 (second) result wrong: %', v_res;
  END IF;
  PERFORM public._t_expect_eq(format('SELECT public._t_status(%L)', v_pa), '3/750.00/null');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pa), '3/null/3');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '4000');

  -- ===== 5. Next-month capacity (PB has a pending claim, so it queues) =====
  -- Others' next total = PA 3 + PI 3 + PF 3992 = 3998; PB queued 1 -> remaining 1
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 3)', v_pb),
    '%Not enough shares available for next month. Remaining: 1.%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pb), '2/1/0');

  -- Same value as today with a queued change: clears the queue, SCHEDULED, shares_next null
  PERFORM public._t_as(v_b);
  v_res := public.request_share_change(v_pb, 2);
  IF v_res->>'status' <> 'SCHEDULED' OR v_res->>'effective_cycle' <> v_next
     OR (v_res->>'shares_now')::int <> 2 OR v_res->>'shares_next' IS NOT NULL THEN
    RAISE EXCEPTION 'Assertion Failed: PB clear-queue result wrong: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pb), '2/null/0');

  -- Next month now fully committed: its own message
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 3)', v_pb),
    '%All 4,000 shares are already committed for next month. Increase is not possible right now.%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pb), '2/null/0');

  -- ===== 6. Same value, nothing queued =====
  PERFORM public._t_as(v_a);
  v_res := public.request_share_change(v_pa, 3);
  IF v_res->>'status' <> 'NO_CHANGE' OR (v_res->>'shares_now')::int <> 3 THEN
    RAISE EXCEPTION 'Assertion Failed: NO_CHANGE result wrong: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT public._t_state(%L)', v_pa), '3/null/3');

  -- ===== 7. Effective amount flows to claims, admin views, stats, summary =====
  PERFORM public._t_as(v_a);
  v_claim := (public.submit_payment_claim(v_pa, v_cycle, 'UPI', 'TXN12PA0001')->>'claim_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT claimed_amount::text || ''/'' || shares_covered::text FROM public.payment_claims WHERE id = %L', v_claim), '750.00/3');

  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_eq(format('SELECT shares::text || ''/'' || expected_amount::text || ''/'' || payment_status FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE profile_id = %L', v_pa), '3/750.00/PENDING');

  -- Public stats use effective shares (snapshot sum is 3999, effective is 4000)
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT sum(committed_shares)::text FROM public.cycle_commitments WHERE cycle_id = %L', v_cycle), '3999');
  PERFORM public._t_as(NULL, 'anon');
  v_res := public.get_public_campaign_stats();
  IF (v_res->>'shares_taken')::int <> 4000 OR (v_res->>'shares_remaining')::int <> 0 THEN
    RAISE EXCEPTION 'Assertion Failed: public stats ignore the adjustment: %', v_res;
  END IF;

  -- Verify: verified_amount 750.00, summary uses effective shares
  PERFORM public._t_as(v_admin);
  PERFORM public.verify_payment_claim(v_claim);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT verified_amount::text FROM public.verified_payments WHERE claim_id = %L', v_claim), '750.00');
  PERFORM public._t_as(v_admin);
  v_res := public.admin_dashboard_summary();
  IF (v_res->>'realized_income')::numeric <> 750 OR (v_res->>'shares_paid_this_cycle')::int <> 3
     OR (v_res->>'pledged_shares')::int <> 4000 THEN
    RAISE EXCEPTION 'Assertion Failed: admin summary wrong: %', v_res;
  END IF;

  -- PI (unpaid) 3 -> 2: reminder text uses the effective amount (500.00, not the 750.00 snapshot)
  PERFORM public._t_as(v_i);
  v_res := public.request_share_change(v_pi, 2);
  IF v_res->>'status' <> 'APPLIED' THEN
    RAISE EXCEPTION 'Assertion Failed: PI 3->2 result wrong: %', v_res;
  END IF;
  PERFORM public._t_as(v_admin);
  v_res := public.admin_send_reminders(v_cycle, ARRAY[v_pi]::uuid[]);
  IF (v_res->>'reminded')::int <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: PI reminder result wrong: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE donor_profile_id = %L AND kind = ''REMINDER'' AND body LIKE ''%%500.00%%'' AND body NOT LIKE ''%%750.00%%''', v_pi), 1);

  -- ===== 8. Next-month overbook with current total below 4000 =====
  -- Free PI's shares now (unpaid deactivation is immediate): current total 3997
  PERFORM public._t_as(v_i);
  PERFORM public.deactivate_donor_profile(v_pi);
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '3997');

  -- PB queues +3 for next month: next total = PA 3 + PB 5 + PF 3992 = 4000
  PERFORM public._t_as(v_b);
  v_res := public.request_share_change(v_pb, 5);
  IF v_res->>'status' <> 'SCHEDULED' OR (v_res->>'shares_next')::int <> 5 THEN
    RAISE EXCEPTION 'Assertion Failed: PB 2->5 queue result wrong: %', v_res;
  END IF;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT public.allocated_shares()::text', '3997');
  PERFORM public._t_expect_eq('SELECT public.next_allocated_shares()::text', '4000');

  -- A new profile fits this month (3997 + 1) but not next month (4000 + 1)
  PERFORM public._t_as(v_n);
  PERFORM public._t_expect_error('SELECT public.register_donor_profile(''Profile N'', NULL, NULL, 1, true)',
    '%Not enough shares available for next month. Remaining: 0.%');
  -- PI fits this month (3997 + 2) but not next month (4000 + 2)
  PERFORM public._t_as(v_i);
  PERFORM public._t_expect_error(format('SELECT public.reactivate_donor_profile(%L)', v_pi),
    '%Not enough shares available for next month. Remaining: 0.%');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_n), 0);
  PERFORM public._t_expect_eq(format('SELECT is_active::text FROM public.donor_profiles WHERE id = %L', v_pi), 'false');

  -- Lower the queue to 4: next total 3999, a 1-share registration now fits both months
  PERFORM public._t_as(v_b);
  v_res := public.request_share_change(v_pb, 4);
  IF (v_res->>'shares_next')::int <> 4 THEN
    RAISE EXCEPTION 'Assertion Failed: PB 5->4 queue result wrong: %', v_res;
  END IF;
  PERFORM public._t_as(v_n);
  v_pn := (public.register_donor_profile('Profile N', NULL, NULL, 1, true)->>'profile_id')::uuid;
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE account_id = %L', v_n), 1);
  PERFORM public._t_expect_eq(format('SELECT expected_amount::text FROM public.cycle_commitments WHERE cycle_id = %L AND donor_profile_id = %L', v_cycle, v_pn), '250.00');

  -- ===== 9. Access =====
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 2)', v_pa), '%Profile not found or unauthorized%');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 2)', v_pa), '%permission denied%');
  PERFORM public._t_as(v_i);
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 1)', v_pi), '%This profile is not active%');

  -- ===== 10. get_payment_instructions is UPI only =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_count('SELECT 1 FROM public.get_payment_instructions()', 1);
  PERFORM public._t_expect_eq(
    'SELECT string_agg(k, '','' ORDER BY k COLLATE "C") FROM (SELECT jsonb_object_keys(to_jsonb(t)) AS k FROM public.get_payment_instructions() t) q',
    'upi_id,upi_qr_url');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error('SELECT * FROM public.get_payment_instructions()', '%permission denied%');
  PERFORM public._t_expect_eq(
    'SELECT string_agg(k, '','' ORDER BY k COLLATE "C") FROM (SELECT jsonb_object_keys(to_jsonb(t)) AS k FROM public.get_guest_upi_info() t) q',
    'upi_id,upi_qr_url');
  -- Bank columns are still in the table
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM information_schema.columns WHERE table_schema = ''public'' AND table_name = ''payment_instructions'' AND column_name LIKE ''bank_%''', '3');

  -- ===== Adjustments table: admin read only, no direct writes =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error('SELECT 1 FROM public.cycle_share_adjustments', '%permission denied%');
  PERFORM public._t_expect_error(format('INSERT INTO public.cycle_share_adjustments (cycle_id, donor_profile_id, previous_shares, new_shares, adjusted_amount) VALUES (%L, %L, 1, 2, 500)', v_cycle, v_pa), '%permission denied%');
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_error('SELECT 1 FROM public.cycle_share_adjustments', '%permission denied%');  -- admin reads via RPCs
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_count('SELECT 1 FROM public.cycle_share_adjustments', 4);
  PERFORM public._t_expect_error('DELETE FROM public.cycle_share_adjustments', '%append-only%');

  -- ===== 11. Audit rows: 8 successful non-NO_CHANGE calls (PA 3, PB 4, PI 1) =====
  PERFORM public._t_expect_eq('SELECT count(*)::text FROM public.audit_logs WHERE action = ''REQUEST_SHARE_CHANGE''', '8');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''REQUEST_SHARE_CHANGE'' AND target_id = %L', v_pa::text), '3');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''REQUEST_SHARE_CHANGE'' AND target_id = %L', v_pb::text), '4');
  PERFORM public._t_expect_eq(format('SELECT count(*)::text FROM public.audit_logs WHERE action = ''REQUEST_SHARE_CHANGE'' AND target_id = %L', v_pi::text), '1');

  RAISE NOTICE 'Test Suite 12: share change, effective amounts and UPI-only instructions PASSED.';
END;
$$;

ROLLBACK;
