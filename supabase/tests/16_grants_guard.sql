-- Test Suite 16: grants guard (least privilege for anon / authenticated), catalog-driven.
--
-- It FAILS when a new table, view, sequence or function appears in `public` without a decision below, and when
-- anon or authenticated hold a privilege that was not decided. To add an object: add it to the right list here, add its
-- GRANT in the same migration, and say why in the commit.
--
-- The checks read only the catalog (pg_class, pg_proc, pg_default_acl, information_schema) plus a few behaviour
-- checks as the real roles, inside a transaction that is rolled back. It needs no fixtures except one account and
-- one profile, so it is also safe to paste into the hosted SQL editor (run it after pushing migrations and after any
-- change to the "automatically expose new tables" API setting).
BEGIN;

-- Helpers must stay callable after SET ROLE: lift the strict default (no PUBLIC EXECUTE on new functions) while they
-- are created, then restore it so the meta-test below sees the real default. Transactional, rolled back at the end.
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
    RAISE EXCEPTION 'Unexpected error for [%]: % (expected %)', p_sql, SQLERRM, p_pattern;
  END;
  RAISE EXCEPTION 'Assertion Failed: no error for [%] (expected %)', p_sql, p_pattern;
END;
$$;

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

-- ==============================================================================
-- The decisions. One list per kind. Everything not listed is a violation.
-- ==============================================================================
CREATE FUNCTION public._t_grants_audit()
RETURNS text[]
LANGUAGE plpgsql
AS $$
DECLARE
  v text[] := '{}';
  r record;
  v_role text;
  v_priv text;
  v_anon oid := (SELECT oid FROM pg_roles WHERE rolname = 'anon');
  v_auth oid := (SELECT oid FROM pg_roles WHERE rolname = 'authenticated');
  v_sig text;
  v_class text;
  v_seen text[] := '{}';

  -- TABLES: every table in public needs an entry (17 today). RLS must be on for each.
  v_known_tables text[] := ARRAY[
    'admin_account', 'audit_logs', 'campaign_admin_settings', 'campaign_cycles', 'campaign_info',
    'commitments', 'cycle_commitments', 'cycle_initialization_logs', 'cycle_share_adjustments',
    'donor_profiles', 'notifications', 'payment_claims', 'payment_instructions', 'payment_reversals',
    'push_subscriptions', 'reminder_logs', 'verified_payments'];
  -- The ONLY direct table reads the API roles have. anon has none. Writes: none, ever (all writes are RPCs).
  v_select_authenticated text[] := ARRAY['donor_profiles', 'notifications'];

  -- FUNCTIONS (signature = name(argtypes) as printed by regprocedure, no spaces)
  -- ANON: guests may call (and authenticated too)
  v_fn_anon text[] := ARRAY['get_guest_upi_info()', 'get_public_campaign_stats()'];
  -- AUTH: signed-in users; each body must check auth.uid()
  v_fn_auth text[] := ARRAY[
    'deactivate_donor_profile(uuid)', 'get_my_current_status(uuid)', 'get_my_payment_history(uuid,text,integer,integer)', 'get_payment_instructions()', 'is_admin()',
    'mark_notification_read(uuid)', 'reactivate_donor_profile(uuid)',
    'register_donor_profile(text,text,text,integer,boolean)', 'request_share_change(uuid,integer)',
    'submit_payment_claim(uuid,text,text,text,text,text)', 'update_donor_profile_details(uuid,text,text)'];
  -- ADMIN: callable by authenticated, but the body must check is_admin() (or service_role)
  v_fn_admin text[] := ARRAY[
    'admin_claim_history(uuid,text,text,text,integer,integer)', 'admin_cycle_overview(text)',
    'admin_login_impact(uuid)',
    'admin_dashboard_summary()', 'admin_list_payments(text,text,text,integer,integer)',
    'admin_list_profiles(text,text,integer,integer)', 'admin_payment_history(text,integer,integer)',
    'admin_payment_queue(text,text,boolean,integer,integer,text)', 'admin_profile_directory(text,text,integer,integer)',
    'admin_send_notification(text,uuid[],text,text)', 'admin_send_reminders(text,uuid[])',
    'bulk_reject_claims(uuid[],text)', 'bulk_verify_claims(uuid[],text)',
    'initialize_cycle_commitments(text)', 'reject_payment_claim(uuid,text)',
    'reverse_verified_payment(uuid,text)', 'update_donor_profile(uuid,text,text)',
    'verify_payment_claim(uuid,text)'];
  -- INTERNAL: no client privilege at all (called by other functions or by pg_cron / service_role)
  v_fn_internal text[] := ARRAY[
    '_admin_cycle_rows(text)', '_initialize_cycle_core(text,text)', 'allocated_shares()', 'campaign_remaining_shares(boolean)', 'claim_cycle_id()', 'claim_cycle_is_open(text)',
    'current_cycle_id()', 'cycle_effective_commitment(text,uuid)', 'ensure_current_cycle()',
    'generate_payment_ref(uuid)', 'lock_campaign()', 'next_allocated_shares()', 'next_cycle_id()',
    '_rejection_reason_from_notes(text)', '_account_is_usable(uuid)', 'release_login_core(uuid,boolean,uuid)',
    'normalize_person_text(text)', '_dedupe_donor_profiles()'];
  -- TRIGGER functions: no client privilege (a DML user never needs EXECUTE on a trigger function)
  v_fn_trigger text[] := ARRAY[
    'enforce_table_immutability()', 'trg_donor_profiles_assign_payment_ref()',
    'trg_donor_profiles_payment_ref_immutable()'];
  -- PLATFORM-OWNED functions: created by the hosting platform, not by our migrations (hosted Postgres 17 has
  -- rls_auto_enable(), an event-trigger helper; local Postgres 15 does not). Exact signature only, no pattern.
  -- Allowlisted does NOT mean unchecked: it must not be executable by anon, authenticated or PUBLIC. It does not
  -- have to exist (a server without it passes silently).
  v_fn_platform text[] := ARRAY['rls_auto_enable()'];
  -- helpers created by this test file itself
  v_test_helpers text[] := ARRAY[
    '_t_as(uuid,text)', '_t_expect_error(text,text)', '_t_expect_denied(text)', '_t_expect_eq(text,text)',
    '_t_grants_audit()'];
BEGIN
  -- ===== relations =====
  FOR r IN
    SELECT c.oid, c.relname, c.relkind, c.relrowsecurity
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v', 'm', 'f', 'S')
  LOOP
    IF r.relkind <> 'r' THEN
      v := v || format('relation without a decision (kind %s): %s', r.relkind, r.relname);
      CONTINUE;
    END IF;
    v_seen := v_seen || r.relname::text;
    IF NOT (r.relname = ANY (v_known_tables)) THEN
      v := v || format('table without a decision: %s', r.relname);
    END IF;
    IF NOT r.relrowsecurity THEN
      v := v || format('RLS is off: %s', r.relname);
    END IF;

    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] LOOP
        IF has_table_privilege(v_role, r.oid, v_priv) THEN
          v := v || format('%s holds %s on %s', v_role, v_priv, r.relname);
        END IF;
      END LOOP;
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES', 'SELECT'] LOOP
        IF has_any_column_privilege(v_role, r.oid, v_priv)
           AND NOT has_table_privilege(v_role, r.oid, v_priv) THEN
          v := v || format('%s holds column-level %s on %s', v_role, v_priv, r.relname);
        END IF;
      END LOOP;
    END LOOP;

    IF has_table_privilege('anon', r.oid, 'SELECT') THEN
      v := v || format('anon holds SELECT on %s (anon has no table access)', r.relname);
    END IF;
    IF has_table_privilege('authenticated', r.oid, 'SELECT') AND NOT (r.relname = ANY (v_select_authenticated)) THEN
      v := v || format('authenticated holds SELECT on %s (not in the allowlist)', r.relname);
    END IF;
    IF NOT has_table_privilege('authenticated', r.oid, 'SELECT') AND r.relname = ANY (v_select_authenticated) THEN
      v := v || format('authenticated lost SELECT on %s (it is in the allowlist)', r.relname);
    END IF;
    IF NOT has_table_privilege('service_role', r.oid, 'SELECT') THEN
      v := v || format('service_role lost SELECT on %s', r.relname);
    END IF;
  END LOOP;

  FOREACH v_sig IN ARRAY v_known_tables LOOP
    IF NOT (v_sig = ANY (v_seen)) THEN
      v := v || format('table in the decision list no longer exists: %s', v_sig);
    END IF;
  END LOOP;

  -- ===== functions =====
  v_seen := '{}';
  FOR r IN
    SELECT p.oid, p.prosrc, p.prosecdef, p.proconfig,
           replace(regexp_replace(p.oid::regprocedure::text, '^public\.', ''), ' ', '') AS sig,
           coalesce(p.proacl, acldefault('f', p.proowner)) AS acl
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
  LOOP
    IF r.sig = ANY (v_test_helpers) THEN CONTINUE; END IF;
    v_seen := v_seen || r.sig;

    -- platform-owned: no decision of ours, but it must never be callable by the API roles or by PUBLIC
    IF r.sig = ANY (v_fn_platform) THEN
      IF EXISTS (SELECT 1 FROM aclexplode(r.acl) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN
        v := v || format('PUBLIC can execute platform function %s', r.sig);
      END IF;
      IF has_function_privilege('anon', r.oid, 'EXECUTE') THEN
        v := v || format('anon can execute platform function %s', r.sig);
      END IF;
      IF has_function_privilege('authenticated', r.oid, 'EXECUTE') THEN
        v := v || format('authenticated can execute platform function %s', r.sig);
      END IF;
      CONTINUE;
    END IF;

    v_class := CASE
      WHEN r.sig = ANY (v_fn_anon) THEN 'ANON'
      WHEN r.sig = ANY (v_fn_auth) THEN 'AUTH'
      WHEN r.sig = ANY (v_fn_admin) THEN 'ADMIN'
      WHEN r.sig = ANY (v_fn_internal) THEN 'INTERNAL'
      WHEN r.sig = ANY (v_fn_trigger) THEN 'TRIGGER'
      ELSE NULL END;

    IF v_class IS NULL THEN
      v := v || format('function without a decision: %s', r.sig);
      CONTINUE;
    END IF;

    IF EXISTS (SELECT 1 FROM aclexplode(r.acl) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE') THEN
      v := v || format('PUBLIC can execute %s', r.sig);
    END IF;
    IF has_function_privilege('anon', r.oid, 'EXECUTE') <> (v_class = 'ANON') THEN
      v := v || format('anon EXECUTE on %s is %s, expected %s (class %s)', r.sig,
                       has_function_privilege('anon', r.oid, 'EXECUTE'), v_class = 'ANON', v_class);
    END IF;
    IF has_function_privilege('authenticated', r.oid, 'EXECUTE') <> (v_class IN ('ANON', 'AUTH', 'ADMIN')) THEN
      v := v || format('authenticated EXECUTE on %s is %s, expected %s (class %s)', r.sig,
                       has_function_privilege('authenticated', r.oid, 'EXECUTE'), v_class IN ('ANON', 'AUTH', 'ADMIN'), v_class);
    END IF;
    IF NOT has_function_privilege('service_role', r.oid, 'EXECUTE') THEN
      v := v || format('service_role lost EXECUTE on %s', r.sig);
    END IF;
    IF v_class IN ('ANON', 'AUTH', 'ADMIN') AND NOT r.prosecdef THEN
      v := v || format('client-callable function is not SECURITY DEFINER: %s', r.sig);
    END IF;
    IF r.prosecdef AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(r.proconfig, '{}')) c WHERE c LIKE 'search_path=%') THEN
      v := v || format('SECURITY DEFINER function without a fixed search_path: %s', r.sig);
    END IF;
    IF v_class = 'AUTH' AND r.prosrc !~ 'auth\.uid\(\)' THEN
      v := v || format('AUTH function does not check auth.uid(): %s', r.sig);
    END IF;
    IF v_class = 'ADMIN' AND r.prosrc !~ '(is_admin\(\)|auth\.role\(\))' THEN
      v := v || format('ADMIN function does not check is_admin() or service_role: %s', r.sig);
    END IF;
  END LOOP;

  FOREACH v_sig IN ARRAY (v_fn_anon || v_fn_auth || v_fn_admin || v_fn_internal || v_fn_trigger) LOOP
    IF NOT (v_sig = ANY (v_seen)) THEN
      v := v || format('function in the decision list no longer exists: %s', v_sig);
    END IF;
  END LOOP;

  -- ===== default privileges for NEW objects created by postgres =====
  FOR r IN
    SELECT d.defaclobjtype AS kind, coalesce(n.nspname, '(all schemas)') AS schema_name, a.grantee, a.privilege_type
    FROM pg_default_acl d
    LEFT JOIN pg_namespace n ON n.oid = d.defaclnamespace
    CROSS JOIN LATERAL aclexplode(d.defaclacl) a
    WHERE d.defaclrole = 'postgres'::regrole
      AND (n.nspname = 'public' OR d.defaclnamespace = 0)
      AND a.grantee IN (v_anon, v_auth, 0)
  LOOP
    v := v || format('default privilege (%s, %s) gives %s %s to %s', r.kind, r.schema_name, r.privilege_type,
                     'new objects', CASE r.grantee WHEN 0 THEN 'PUBLIC' WHEN v_anon THEN 'anon' ELSE 'authenticated' END);
  END LOOP;
  IF NOT EXISTS (
    SELECT 1 FROM pg_default_acl d
    WHERE d.defaclrole = 'postgres'::regrole AND d.defaclnamespace = 0 AND d.defaclobjtype = 'f'
  ) THEN
    v := v || 'PUBLIC still gets EXECUTE on new functions by default (global default privilege for postgres is not revoked)';
  END IF;

  -- ===== schema level =====
  IF has_schema_privilege('anon', 'public', 'CREATE') OR has_schema_privilege('authenticated', 'public', 'CREATE') THEN
    v := v || 'an API role can CREATE objects in schema public';
  END IF;

  RETURN v;
END;
$$;

-- strict default restored (this is the default every real migration runs under)
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

DO $$
DECLARE
  v_admin uuid := '11111111-1616-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-1616-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-1616-4bbb-bbbb-bbbbbbbbbbbb';
  v_p uuid;
  v_viol text[];
  v_t text;
  v_col text;
  v_msg text;
  v_select_ok text[] := ARRAY['donor_profiles', 'notifications'];
  v_existed boolean;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin16@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a16@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b16@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin 16') ON CONFLICT (user_id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours) VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;
  IF public.allocated_shares() > 3990 THEN
    RAISE EXCEPTION 'Precondition failed: the campaign is nearly full. Run supabase db reset first.';
  END IF;

  -- ===== 1. The catalog audit must be clean =====
  v_viol := public._t_grants_audit();
  IF coalesce(array_length(v_viol, 1), 0) > 0 THEN
    RAISE EXCEPTION E'Grants guard found % violation(s):\n  - %', array_length(v_viol, 1), array_to_string(v_viol, E'\n  - ');
  END IF;

  -- ===== 2. Behaviour as the real roles =====
  PERFORM public._t_as(v_a);
  v_p := (public.register_donor_profile('Grants Donor', NULL, '+919876543216', 1, true)->>'profile_id')::uuid;

  FOR v_t IN SELECT relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE n.nspname = 'public' AND c.relkind = 'r' ORDER BY 1
  LOOP
    SELECT a.attname INTO v_col FROM pg_attribute a
    WHERE a.attrelid = ('public.' || quote_ident(v_t))::regclass AND a.attnum > 0 AND NOT a.attisdropped
    ORDER BY a.attnum LIMIT 1;

    FOR v_msg IN SELECT unnest(ARRAY['anon', 'authenticated'])
    LOOP
      PERFORM public._t_as(CASE WHEN v_msg = 'anon' THEN NULL ELSE v_a END, v_msg);
      PERFORM public._t_expect_denied(format('INSERT INTO public.%I DEFAULT VALUES', v_t));
      PERFORM public._t_expect_denied(format('UPDATE public.%I SET %I = %I WHERE false', v_t, v_col, v_col));
      PERFORM public._t_expect_denied(format('DELETE FROM public.%I WHERE false', v_t));
      PERFORM public._t_expect_denied(format('TRUNCATE public.%I', v_t));
      IF v_msg = 'anon' OR NOT (v_t = ANY (v_select_ok)) THEN
        PERFORM public._t_expect_denied(format('SELECT 1 FROM public.%I', v_t));
      ELSE
        EXECUTE format('SELECT count(*) FROM public.%I', v_t);   -- allowed, must not raise
      END IF;
    END LOOP;
  END LOOP;

  -- update_donor_profile: admin only (an owner must not be able to change phone_number)
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_p, 'Grants Donor', '+919999999999'),
                                 'Unauthorized: Administrative privileges required.');
  PERFORM public._t_as(v_b);
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_p, 'Grants Donor', '+919999999999'),
                                 'Unauthorized: Administrative privileges required.');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_error(format('SELECT public.update_donor_profile(%L, %L, %L)', v_p, 'Grants Donor', '+919999999999'),
                                 '%permission denied%');
  PERFORM public._t_as(v_admin);
  PERFORM public.update_donor_profile(v_p, 'Grants Donor', '+919999999999');
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_expect_eq(format('SELECT phone_number FROM public.donor_profiles WHERE id = %L', v_p), '+919999999999');

  -- the internal helpers cannot be called by the API roles
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_denied('SELECT public.current_cycle_id()');
  PERFORM public._t_expect_denied('SELECT public.next_cycle_id()');
  PERFORM public._t_expect_denied('SELECT public.ensure_current_cycle()');
  PERFORM public._t_expect_denied('SELECT public.lock_campaign()');
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_denied('SELECT public.is_admin()');
  PERFORM public._t_expect_denied('SELECT * FROM public.get_payment_instructions()');

  -- ===== 3. The guard itself must be able to fail (meta-test, everything rolled back) =====
  PERFORM public._t_as(NULL, 'postgres');
  EXECUTE 'CREATE TABLE public._t_new_table (id int)';
  EXECUTE 'CREATE FUNCTION public._t_new_fn() RETURNS int LANGUAGE sql AS ''SELECT 1''';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%table without a decision: _t_new_table%' THEN
    RAISE EXCEPTION 'Meta-test failed: a new table without a decision was not reported: %', v_viol;
  END IF;
  IF array_to_string(v_viol, '|') NOT LIKE '%function without a decision: _t_new_fn()%' THEN
    RAISE EXCEPTION 'Meta-test failed: a new function without a decision was not reported: %', v_viol;
  END IF;
  -- the new table must NOT have picked up default grants for the API roles
  IF array_to_string(v_viol, '|') ~ '(anon|authenticated) holds [A-Z]+ on _t_new_table' THEN
    RAISE EXCEPTION 'Meta-test failed: a new table received default privileges for an API role: %', v_viol;
  END IF;
  IF array_to_string(v_viol, '|') LIKE '%PUBLIC can execute _t_new_fn%' THEN
    RAISE EXCEPTION 'Meta-test failed: a new function is executable by PUBLIC by default: %', v_viol;
  END IF;

  EXECUTE 'GRANT INSERT ON public._t_new_table TO authenticated';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%authenticated holds INSERT on _t_new_table%' THEN
    RAISE EXCEPTION 'Meta-test failed: an INSERT grant on a new table was not reported: %', v_viol;
  END IF;

  EXECUTE 'GRANT UPDATE ON public.campaign_cycles TO authenticated';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%authenticated holds UPDATE on campaign_cycles%' THEN
    RAISE EXCEPTION 'Meta-test failed: an UPDATE grant on campaign_cycles was not reported: %', v_viol;
  END IF;
  EXECUTE 'REVOKE UPDATE ON public.campaign_cycles FROM authenticated';

  EXECUTE 'GRANT INSERT ON public.donor_profiles TO anon';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%anon holds INSERT on donor_profiles%' THEN
    RAISE EXCEPTION 'Meta-test failed: an INSERT grant to anon on donor_profiles was not reported: %', v_viol;
  END IF;
  EXECUTE 'REVOKE INSERT ON public.donor_profiles FROM anon';

  EXECUTE 'GRANT SELECT ON public.audit_logs TO authenticated';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%authenticated holds SELECT on audit_logs%' THEN
    RAISE EXCEPTION 'Meta-test failed: an extra SELECT grant was not reported: %', v_viol;
  END IF;
  EXECUTE 'REVOKE SELECT ON public.audit_logs FROM authenticated';

  EXECUTE 'GRANT EXECUTE ON FUNCTION public.ensure_current_cycle() TO authenticated';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%authenticated EXECUTE on ensure_current_cycle()%' THEN
    RAISE EXCEPTION 'Meta-test failed: an EXECUTE grant on an internal function was not reported: %', v_viol;
  END IF;
  EXECUTE 'REVOKE EXECUTE ON FUNCTION public.ensure_current_cycle() FROM authenticated';

  EXECUTE 'GRANT EXECUTE ON FUNCTION public.lock_campaign() TO PUBLIC';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%PUBLIC can execute lock_campaign()%' THEN
    RAISE EXCEPTION 'Meta-test failed: a PUBLIC EXECUTE grant was not reported: %', v_viol;
  END IF;
  EXECUTE 'REVOKE EXECUTE ON FUNCTION public.lock_campaign() FROM PUBLIC';

  -- ----- platform-owned function rls_auto_enable(): allowlisted, but with an ACL check -----
  -- Local Postgres 15 does not have it, hosted Postgres 17 does. When it is missing it is created here and dropped
  -- again below; when it exists (hosted) the real one is used and only its grants are toggled, inside this
  -- rolled-back transaction, and ended with the same ACL it had (nothing for PUBLIC, anon, authenticated).
  v_existed := to_regprocedure('public.rls_auto_enable()') IS NOT NULL;
  IF NOT v_existed THEN
    EXECUTE 'CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger LANGUAGE plpgsql AS ''BEGIN NULL; END;''';
  END IF;

  -- (a) PUBLIC execute, which is the Postgres default for a new function, must FAIL the guard
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.rls_auto_enable() TO PUBLIC';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%PUBLIC can execute platform function rls_auto_enable()%' THEN
    RAISE EXCEPTION 'Meta-test failed: PUBLIC EXECUTE on the platform function was not reported: %', v_viol;
  END IF;
  IF array_to_string(v_viol, '|') LIKE '%function without a decision: rls_auto_enable()%' THEN
    RAISE EXCEPTION 'Meta-test failed: rls_auto_enable() is on the allowlist but was reported as undecided: %', v_viol;
  END IF;

  -- (a2) anon and authenticated EXECUTE must fail it too
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.rls_auto_enable() TO anon, authenticated';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%anon can execute platform function rls_auto_enable()%'
     OR array_to_string(v_viol, '|') NOT LIKE '%authenticated can execute platform function rls_auto_enable()%' THEN
    RAISE EXCEPTION 'Meta-test failed: anon / authenticated EXECUTE on the platform function was not reported: %', v_viol;
  END IF;

  -- (b) revoked from PUBLIC, anon and authenticated: the guard has nothing to say about it
  EXECUTE 'REVOKE EXECUTE ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') LIKE '%rls_auto_enable%' THEN
    RAISE EXCEPTION 'Meta-test failed: a locked-down platform function was still reported: %', v_viol;
  END IF;

  -- (d) the allowlist is an exact signature: another argument list or a similar name is still undecided
  EXECUTE 'CREATE FUNCTION public.rls_auto_enable(int) RETURNS int LANGUAGE sql AS ''SELECT 1''';
  EXECUTE 'CREATE FUNCTION public.rls_auto_enable_x() RETURNS int LANGUAGE sql AS ''SELECT 1''';
  v_viol := public._t_grants_audit();
  IF array_to_string(v_viol, '|') NOT LIKE '%function without a decision: rls_auto_enable(integer)%'
     OR array_to_string(v_viol, '|') NOT LIKE '%function without a decision: rls_auto_enable_x()%' THEN
    RAISE EXCEPTION 'Meta-test failed: the platform allowlist matched more than the exact signature: %', v_viol;
  END IF;
  EXECUTE 'DROP FUNCTION public.rls_auto_enable(int)';
  EXECUTE 'DROP FUNCTION public.rls_auto_enable_x()';

  -- (c) clean up what this test created
  IF NOT v_existed THEN
    EXECUTE 'DROP FUNCTION public.rls_auto_enable()';
  END IF;

  EXECUTE 'DROP TABLE public._t_new_table';
  EXECUTE 'DROP FUNCTION public._t_new_fn()';

  -- and clean again after the meta-test cleanup
  v_viol := public._t_grants_audit();
  IF coalesce(array_length(v_viol, 1), 0) > 0 THEN
    RAISE EXCEPTION E'Grants guard is not clean after the meta-test cleanup:\n  - %', array_to_string(v_viol, E'\n  - ');
  END IF;

  RAISE NOTICE 'Test Suite 16: grants guard checks PASSED.';
END;
$$;

ROLLBACK;
