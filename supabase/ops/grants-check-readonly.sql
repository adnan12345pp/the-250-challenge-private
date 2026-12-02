-- Grants check, READ ONLY. For the PRODUCTION project (and fine anywhere else).
--
-- It reads the catalog and nothing else: no INSERT, no UPDATE, no DELETE, no CREATE, no ALTER, no fixtures, no
-- test accounts, no meta-test. The transaction is also switched to read-only first, so a mistake in this file would
-- fail instead of writing. Paste it into the SQL editor (or: psql -v ON_ERROR_STOP=1 -f this file).
--
-- Result: an error that lists every violation, or one row "Grants check (read-only): PASSED".
--
-- The decision lists below are the same lists as in supabase/tests/16_grants_guard.sql (a unit test compares them, so
-- they cannot drift apart). The FULL test 16 (behaviour as real roles, meta-test) runs on STAGING only, because it
-- creates rows and objects (rolled back, but still writes). When a migration adds a table or function, update BOTH
-- files in the same commit.

DO $$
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
BEGIN
  -- Any write below would now fail. (set_config, not a write to data; it lasts for this transaction only.)
  PERFORM set_config('transaction_read_only', 'on', true);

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

  IF coalesce(array_length(v, 1), 0) > 0 THEN
    RAISE EXCEPTION E'Grants check found % violation(s):\n  - %', array_length(v, 1), array_to_string(v, E'\n  - ');
  END IF;

  RAISE NOTICE 'Grants check (read-only): PASSED.';
END;
$$;

-- Only reached when the block above did not raise (the editor and psql with ON_ERROR_STOP stop at an error).
SELECT 'Grants check (read-only): PASSED' AS result;
