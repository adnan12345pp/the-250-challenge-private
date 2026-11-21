-- Test Suite 08: RLS isolation (donor / anon / admin) and write lockdown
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

CREATE FUNCTION public._t_try(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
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

CREATE FUNCTION public._t_expect_some(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_n int;
BEGIN
  EXECUTE 'SELECT count(*) FROM (' || p_sql || ') q' INTO v_n;
  IF v_n < 1 THEN
    RAISE EXCEPTION 'Assertion Failed: [%] expected at least 1 row, got 0', p_sql;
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

-- Denied = the role has no privilege at all (stricter than "hidden"): insufficient_privilege is REQUIRED
CREATE FUNCTION public._t_expect_denied(p_sql text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN insufficient_privilege THEN
    RETURN;
  END;
  RAISE EXCEPTION 'Assertion Failed: expected permission denied for [%] but it ran', p_sql;
END;
$$;

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  v_cycle text := public.current_cycle_id();
  v_pa uuid; v_pb uuid; v_ca uuid; v_vp uuid;
  v_res jsonb;
  v_name text;
  v_is_admin boolean;
  v_na int; v_nb int; v_nt int;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- ===== Data setup =====
  PERFORM public._t_as(v_a);
  v_pa := (public.register_donor_profile('Donor A', NULL, '+919876543201', 2, true)->>'profile_id')::uuid;
  PERFORM public._t_as(v_b);
  v_pb := (public.register_donor_profile('Donor B', NULL, '+919876543202', 2, true)->>'profile_id')::uuid;

  PERFORM public._t_as(v_admin);
  PERFORM public.initialize_cycle_commitments(v_cycle);

  PERFORM public._t_as(v_a);
  v_ca := (public.submit_payment_claim(v_pa, v_cycle, 'UPI', 'TXNRLS000001')->>'claim_id')::uuid;

  PERFORM public._t_as(v_admin);
  v_vp := (public.verify_payment_claim(v_ca)->>'verified_payment_id')::uuid;
  PERFORM public.reverse_verified_payment(v_vp, 'Reversal for RLS test data');

  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.reminder_logs (donor_profile_id, cycle_id, reminder_type, delivery_status)
  VALUES (v_pa, v_cycle, 'TEST', 'ACCEPTED_BY_SERVICE');

  -- Push subscriptions have no client write path any more (the Web Push stage adds an RPC), so the fixture row is
  -- inserted as the owner of the table. Notifications: one for A, one for B.
  INSERT INTO public.push_subscriptions (account_id, endpoint, p256dh, auth_key)
  VALUES (v_a, 'https://push.example/a', 'k', 'a');
  INSERT INTO public.notifications (account_id, kind, title, body) VALUES
    (v_a, 'ANNOUNCEMENT', 'For A', 'x'),
    (v_b, 'ANNOUNCEMENT', 'For B', 'y');
  SELECT count(*) INTO v_na FROM public.notifications WHERE account_id = v_a;
  SELECT count(*) INTO v_nb FROM public.notifications WHERE account_id = v_b;
  SELECT count(*) INTO v_nt FROM public.notifications;
  IF v_na < 1 OR v_nb < 1 THEN
    RAISE EXCEPTION 'Assertion Failed: notification fixture missing (A %, B %).', v_na, v_nb;
  END IF;

  -- ===== Donor B: SELECT only on donor_profiles and notifications, own rows only =====
  PERFORM public._t_as(v_b);

  -- cross-account isolation on the tables that KEEP their grant (RLS decides)
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE id = %L', v_pa), 0);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE id = %L', v_pb), 1);
  PERFORM public._t_expect_count('SELECT 1 FROM public.donor_profiles', 1);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_a), 0);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_b), v_nb);
  PERFORM public._t_expect_count('SELECT 1 FROM public.notifications', v_nb);

  -- tables that lost their SELECT grant: permission denied (the RLS policies stay as defence in depth)
  PERFORM public._t_expect_denied(format('SELECT 1 FROM public.commitments WHERE donor_profile_id = %L', v_pb));
  PERFORM public._t_expect_denied('SELECT 1 FROM public.commitments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.cycle_commitments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.cycle_share_adjustments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.verified_payments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_reversals');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.reminder_logs');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.audit_logs');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.admin_account');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_admin_settings');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_instructions');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.cycle_initialization_logs');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.push_subscriptions');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_info');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_cycles');

  -- RPC-level isolation: that data is reachable only through RPCs, and only your own
  v_res := public.get_my_current_status(v_pb);
  IF v_res->>'profile_id' <> v_pb::text OR (v_res->>'shares')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: B cannot read own status through the RPC: %', v_res;
  END IF;
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_pa), 'Profile not found or unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.request_share_change(%L, 3)', v_pa), 'Profile not found or unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.deactivate_donor_profile(%L)', v_pa), 'Profile not found or unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.reactivate_donor_profile(%L)', v_pa), 'Profile not found or unauthorized%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, ''UPI'', NULL)', v_pa, v_cycle), '%Invalid, inactive, or unowned donor profile%');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, NULL, NULL, 10, 0)', 'Unauthorized%');
  PERFORM public._t_expect_error('SELECT public.admin_dashboard_summary()', 'Unauthorized%');
  PERFORM public._t_expect_count('SELECT 1 FROM public.get_payment_instructions()', 1);

  -- Metadata role claims must not grant admin
  PERFORM set_config('request.jwt.claims', json_build_object(
    'sub', v_b, 'role', 'authenticated',
    'user_metadata', json_build_object('role', 'admin'),
    'app_metadata', json_build_object('role', 'admin'))::text, true);
  v_is_admin := public.is_admin();
  IF v_is_admin IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: metadata role claim granted admin.';
  END IF;
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_error('SELECT * FROM public.admin_list_payments(NULL, NULL, NULL, 10, 0)', 'Unauthorized%');
  PERFORM public._t_as(v_b);

  -- Direct writes denied
  PERFORM public._t_expect_error('INSERT INTO public.commitments (donor_profile_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.donor_profiles SET full_name = ''x''', '%permission denied%');
  PERFORM public._t_expect_error(format('INSERT INTO public.donor_profiles (account_id, full_name) VALUES (%L, %L)', v_b, 'Direct Insert'), '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.notifications SET title = ''x''', '%permission denied%');
  PERFORM public._t_expect_error('DELETE FROM public.notifications', '%permission denied%');
  PERFORM public._t_expect_error('DELETE FROM public.payment_claims', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.cycle_commitments (cycle_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.verified_payments (claim_id) VALUES (NULL)', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.payment_reversals (reason) VALUES (''x'')', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.audit_logs (action, target_type, target_id) VALUES (''x'', ''x'', ''x'')', '%permission denied%');
  PERFORM public._t_expect_error('DELETE FROM public.audit_logs', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.admin_account SET label = ''x''', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.campaign_info SET trust_name = ''Hacked''', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.campaign_admin_settings SET reminder_cooldown_hours = 1', '%permission denied%');
  PERFORM public._t_expect_error('UPDATE public.campaign_cycles SET is_active = false', '%permission denied%');
  PERFORM public._t_expect_error('TRUNCATE public.campaign_cycles', '%permission denied%');

  -- Whatever was attempted above changed nothing
  PERFORM public._t_as(NULL, 'postgres');
  SELECT trust_name INTO v_name FROM public.campaign_info WHERE key = 'main_campaign';
  IF v_name = 'Hacked' THEN
    RAISE EXCEPTION 'Assertion Failed: donor modified campaign_info.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' AND reminder_cooldown_hours = 48) THEN
    RAISE EXCEPTION 'Assertion Failed: donor modified campaign_admin_settings.';
  END IF;

  -- ===== Donor A: own notification only; push subscriptions have no client path =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_a), v_na);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.notifications WHERE account_id = %L', v_b), 0);
  PERFORM public._t_expect_denied('SELECT 1 FROM public.push_subscriptions');
  PERFORM public._t_expect_error(
    format('INSERT INTO public.push_subscriptions (account_id, endpoint, p256dh, auth_key) VALUES (%L, %L, %L, %L)', v_a, 'https://push.example/new', 'k', 'a'),
    '%permission denied%');
  PERFORM public._t_expect_error(
    format('INSERT INTO public.push_subscriptions (account_id, endpoint, p256dh, auth_key) VALUES (%L, %L, %L, %L)', v_b, 'https://push.example/x', 'k', 'a'),
    '%permission denied%');
  v_res := public.get_my_current_status(v_pa);
  IF v_res->>'profile_id' <> v_pa::text THEN
    RAISE EXCEPTION 'Assertion Failed: A cannot read own status: %', v_res;
  END IF;
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_pb), 'Profile not found or unauthorized%');

  -- ===== Anonymous: no table privileges at all =====
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.donor_profiles');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.notifications');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.commitments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.cycle_commitments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.verified_payments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.audit_logs');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.admin_account');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_admin_settings');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_instructions');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_info');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_cycles');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.push_subscriptions');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.reminder_logs');
  PERFORM public._t_expect_error('INSERT INTO public.donor_profiles (full_name) VALUES (''Anon'')', '%permission denied%');
  PERFORM public._t_expect_error('INSERT INTO public.campaign_cycles (id, cycle_label, start_date, end_date, due_date) VALUES (''2099-01'', ''x'', current_date, current_date, current_date)', '%permission denied%');

  -- the two public RPCs still work for guests
  PERFORM public._t_expect_count('SELECT 1 FROM public.get_guest_upi_info()', 1);
  v_res := public.get_public_campaign_stats();
  IF (v_res->>'max_shares')::int <> 4000 THEN
    RAISE EXCEPTION 'Assertion Failed: guest stats RPC failed: %', v_res;
  END IF;

  PERFORM public._t_expect_error('SELECT * FROM public.get_payment_instructions()', '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.register_donor_profile(%L, %L, %L, %L, %L)', 'Anon', NULL::text, NULL::text, 1, true), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.submit_payment_claim(%L, %L, %L)', v_pa, v_cycle, 'UPI'), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.deactivate_donor_profile(%L)', v_pa), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.get_my_current_status(%L)', v_pa), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.verify_payment_claim(%L)', v_ca), '%permission denied%');
  PERFORM public._t_expect_error(format('SELECT public.initialize_cycle_commitments(%L)', v_cycle), '%permission denied%');
  PERFORM public._t_expect_error('SELECT public.is_admin()', '%permission denied%');

  -- ===== Admin: every profile and notification through RLS, everything else through RPCs =====
  PERFORM public._t_as(v_admin);
  PERFORM public._t_expect_count(format('SELECT 1 FROM public.donor_profiles WHERE id IN (%L, %L)', v_pa, v_pb), 2);
  PERFORM public._t_expect_count('SELECT 1 FROM public.notifications', v_nt);
  -- no direct table reads for the admin either: the admin screens use the admin RPCs
  PERFORM public._t_expect_denied('SELECT 1 FROM public.cycle_commitments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_claims');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.verified_payments');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.payment_reversals');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.reminder_logs');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.audit_logs');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.admin_account');
  PERFORM public._t_expect_denied('SELECT 1 FROM public.campaign_admin_settings');
  PERFORM public._t_expect_some('SELECT 1 FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0)');
  PERFORM public._t_expect_some('SELECT 1 FROM public.admin_list_profiles(NULL, NULL, 50, 0)');
  v_res := public.admin_dashboard_summary();
  IF v_res IS NULL THEN
    RAISE EXCEPTION 'Assertion Failed: admin_dashboard_summary returned NULL.';
  END IF;
  IF public.is_admin() IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: the admin account must be recognised by is_admin().';
  END IF;

  RAISE NOTICE 'Test Suite 08: RLS isolation and write lockdown checks PASSED.';
END;
$$;

ROLLBACK;