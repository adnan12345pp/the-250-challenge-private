-- Test Suite 22: duplicate family-member prevention (migration 20261129000001)
--
-- Rule under test: within ONE login, a profile whose normalized full name AND normalized C/o both equal another
-- profile of that login is refused (register_donor_profile, update_donor_profile_details) and a unique index backs it
-- up. Same name with a different C/o is allowed. Deactivated profiles count. Released profiles (account_id NULL) do
-- not. The concurrent case (an add racing an edit) is scripts/race-duplicate-profile.ps1 with 22b_race_duplicate_profile.sql.
BEGIN;

-- Helpers are created by this transaction and called after SET ROLE; since migration 20261121000001 new functions no
-- longer get PUBLIC EXECUTE, so that default is lifted for this rolled-back transaction only.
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

CREATE FUNCTION public._t_eq(p_label text, p_actual anyelement, p_expected anyelement)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_actual IS DISTINCT FROM p_expected THEN
    RAISE EXCEPTION 'Assertion Failed: % expected [%], got [%]', p_label, p_expected, p_actual;
  END IF;
END;
$$;

-- registers through the real RPC as the current role (1 share); returns the new profile id
CREATE FUNCTION public._t_reg(p_name text, p_care_of text)
RETURNS uuid LANGUAGE plpgsql AS $$
BEGIN
  RETURN (public.register_donor_profile(p_name, p_care_of, NULL, 1, true)->>'profile_id')::uuid;
END;
$$;

DO $$
DECLARE
  v_a uuid := 'aaaaaaaa-2222-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-2222-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-2222-4ccc-cccc-cccccccccccc';
  v_msg constant text := 'This family member is already on your login.%';
  v_p1 uuid; v_p2 uuid; v_p3 uuid; v_p_solo uuid; v_p_ml uuid;
  v_n int;
  v_constraint text;
  v_changed int;
  v_r jsonb;
  v_t0 timestamptz := now() - interval '1 hour';
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_a, 'a22@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b22@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c22@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;
  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- ===== 1. the normalization function =====
  PERFORM public._t_eq('case and spaces', public.normalize_person_text('  Muhammed   ALI '), 'muhammed ali');
  PERFORM public._t_eq('dots', public.normalize_person_text('M.P. Ali'), 'mp ali');
  PERFORM public._t_eq('curly apostrophe', public.normalize_person_text(U&'D\2019Souza'), 'dsouza');
  PERFORM public._t_eq('straight apostrophe', public.normalize_person_text('D''Souza'), 'dsouza');
  PERFORM public._t_eq('hyphen is a space', public.normalize_person_text('Abdul-Rahman'), 'abdul rahman');
  PERFORM public._t_eq('brackets', public.normalize_person_text('Ali (Father)'), 'ali father');
  PERFORM public._t_eq('full-width letters', public.normalize_person_text(U&'\FF21\FF2C\FF29'), 'ali');
  PERFORM public._t_eq('non-breaking space', public.normalize_person_text('Ali' || chr(160) || 'Khan'), 'ali khan');
  PERFORM public._t_eq('zero-width joiner removed', public.normalize_person_text(U&'\0D28' || chr(8205) || U&'\0D28'), U&'\0D28\0D28');
  PERFORM public._t_eq('zero-width non-joiner removed', public.normalize_person_text(U&'\0D28' || chr(8204) || U&'\0D28'), U&'\0D28\0D28');
  PERFORM public._t_eq('malayalam kept as is', public.normalize_person_text(U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D \0D05\0D32\0D3F'), U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D \0D05\0D32\0D3F');
  PERFORM public._t_eq('malayalam vowel signs are NOT stripped', public.normalize_person_text(U&'\0D2E\0D4B\0D39\0D7B'), U&'\0D2E\0D4B\0D39\0D7B');
  PERFORM public._t_eq('different malayalam names stay different',
                       public.normalize_person_text(U&'\0D2E\0D4B\0D39\0D7B') = public.normalize_person_text(U&'\0D2E\0D4B\0D39'), false);
  PERFORM public._t_eq('NULL', public.normalize_person_text(NULL), '');
  PERFORM public._t_eq('empty', public.normalize_person_text(''), '');
  PERFORM public._t_eq('only punctuation', public.normalize_person_text(' . ( ) '), '');

  -- IMMUTABLE is required for the index; every built-in it uses must be immutable too (read from pg_proc)
  PERFORM public._t_eq('normalize_person_text is IMMUTABLE',
    (SELECT provolatile FROM pg_proc WHERE oid = 'public.normalize_person_text(text)'::regprocedure), 'i'::"char");
  SELECT count(*) INTO v_n FROM pg_proc p
  WHERE p.pronamespace = 'pg_catalog'::regnamespace
    AND p.proname IN ('normalize', 'lower', 'btrim', 'regexp_replace')
    AND p.provolatile <> 'i';
  PERFORM public._t_eq('normalize / lower / btrim / regexp_replace are all immutable', v_n, 0);

  -- ===== 2. registering: duplicates refused, a different C/o allowed =====
  PERFORM public._t_as(v_a);
  v_p1 := public._t_reg('Ali Khan', 'Father');

  PERFORM public._t_expect_error($q$SELECT public._t_reg('Ali Khan', 'Father')$q$, v_msg);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('  ali   KHAN ', 'father')$q$, v_msg);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('Ali Khan', 'FATHER.')$q$, v_msg);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('A.li Khan', '(Father)')$q$, v_msg);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('Ali' || chr(8205) || ' Khan', 'Father')$q$, v_msg);
  PERFORM public._t_expect_error($q$SELECT public._t_reg(U&'\FF21\FF2C\FF29 \FF2B\FF28\FF21\FF2E', 'Father')$q$, v_msg);

  -- a refused attempt leaves nothing behind
  PERFORM public._t_as(NULL, 'postgres');
  SELECT count(*) INTO v_n FROM public.donor_profiles WHERE account_id = v_a;
  PERFORM public._t_eq('refused adds created no profile', v_n, 1);
  PERFORM public._t_eq('refused adds took no shares', public.allocated_shares()::int, 1);
  PERFORM public._t_as(v_a);

  -- same name with a different C/o is allowed; the no-C/o version is allowed once
  v_p2 := public._t_reg('Ali Khan', 'Mother');
  v_p3 := public._t_reg('Ali Khan', NULL);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('ali khan', '   ')$q$, v_msg);   -- blank C/o equals blank C/o
  v_p_solo := public._t_reg('Solo Person', NULL);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('  solo person ', '')$q$, v_msg);

  -- Malayalam: exact comparison after NFKC and zero-width removal
  v_p_ml := public._t_reg(U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D \0D05\0D32\0D3F', U&'\0D2A\0D3F\0D24\0D3E\0D35\0D4D');
  PERFORM public._t_expect_error($q$SELECT public._t_reg(U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D' || chr(8204) || U&' \0D05\0D32\0D3F', U&'\0D2A\0D3F\0D24\0D3E\0D35\0D4D')$q$, v_msg);
  PERFORM public._t_reg(U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D \0D05\0D32\0D3F', U&'\0D2E\0D3E\0D24\0D3E\0D35\0D4D');          -- different C/o: fine
  PERFORM public._t_reg(U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D \0D37\0D3E\0D2B\0D3F', U&'\0D2A\0D3F\0D24\0D3E\0D35\0D4D');         -- different name: fine

  -- another login may have the very same name and C/o
  PERFORM public._t_as(v_b);
  PERFORM public._t_reg('Ali Khan', 'Father');
  PERFORM public._t_as(v_a);

  -- ===== 3. deactivated profiles still count =====
  PERFORM public.deactivate_donor_profile(v_p1);
  PERFORM public._t_expect_error($q$SELECT public._t_reg('Ali Khan', 'Father')$q$, v_msg);
  PERFORM public.reactivate_donor_profile(v_p1);         -- reactivation can never conflict: uniqueness holds across all
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_eq('profile is active again', (SELECT is_active FROM public.donor_profiles WHERE id = v_p1), true);
  PERFORM public._t_as(v_a);

  -- ===== 4. editing =====
  -- into a duplicate of ANOTHER profile: refused, and the row is unchanged
  PERFORM public._t_expect_error(format($q$SELECT public.update_donor_profile_details(%L, 'Ali Khan', 'Father')$q$, v_p2), v_msg);
  PERFORM public._t_expect_error(format($q$SELECT public.update_donor_profile_details(%L, ' ali khan', 'FATHER ')$q$, v_p2), v_msg);
  PERFORM public._t_expect_error(format($q$SELECT public.update_donor_profile_details(%L, 'Ali Khan', '')$q$, v_p2), v_msg);   -- equals the no-C/o one
  PERFORM public._t_as(NULL, 'postgres');
  PERFORM public._t_eq('refused edit changed nothing', (SELECT care_of FROM public.donor_profiles WHERE id = v_p2), 'Mother');
  PERFORM public._t_as(v_a);
  -- changing only the case or the spacing of its OWN name is fine (a profile never conflicts with itself)
  v_r := public.update_donor_profile_details(v_p2, 'ali  khan', 'MOTHER');
  PERFORM public._t_eq('own case/space edit is saved', v_r->>'changed', 'true');
  -- unchanged stays a quiet no-op
  v_r := public.update_donor_profile_details(v_p2, 'ali  khan', 'MOTHER');
  PERFORM public._t_eq('unchanged edit is a no-op', v_r->>'changed', 'false');
  -- a genuinely different C/o is fine
  v_r := public.update_donor_profile_details(v_p2, 'Ali Khan', 'Uncle');
  PERFORM public._t_eq('edit to a different C/o', v_r->>'changed', 'true');
  -- a DEACTIVATED profile counts for edits too
  PERFORM public.deactivate_donor_profile(v_p_solo);
  PERFORM public._t_expect_error(format($q$SELECT public.update_donor_profile_details(%L, 'Solo Person', '')$q$, v_p3), v_msg);

  -- ===== 5. released profiles (account_id NULL) do not count =====
  PERFORM public._t_as(NULL, 'postgres');
  UPDATE public.donor_profiles SET account_id = NULL, is_active = false WHERE id = v_p_ml;
  PERFORM public._t_as(v_a);
  PERFORM public._t_reg(U&'\0D2E\0D41\0D39\0D2E\0D4D\0D2E\0D26\0D4D \0D05\0D32\0D3F', U&'\0D2A\0D3F\0D24\0D3E\0D35\0D4D');          -- same name and C/o as the released one: allowed
  PERFORM public._t_as(NULL, 'postgres');
  INSERT INTO public.donor_profiles (account_id, full_name, care_of) VALUES (NULL, 'Released Twin', 'X'), (NULL, 'released twin', 'x');
  SELECT count(*) INTO v_n FROM public.donor_profiles WHERE account_id IS NULL AND public.normalize_person_text(full_name) = 'released twin';
  PERFORM public._t_eq('two released profiles with the same key can coexist', v_n, 2);

  -- ===== 6. the unique index is the backstop even when the functions are bypassed =====
  BEGIN
    INSERT INTO public.donor_profiles (account_id, full_name, care_of) VALUES (v_a, 'ali KHAN', 'father');
    RAISE EXCEPTION 'Assertion Failed: the index let a direct duplicate insert through';
  EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
  END;
  PERFORM public._t_eq('direct insert hit the person index', v_constraint, 'uq_donor_profiles_login_person');

  v_constraint := NULL;
  BEGIN
    UPDATE public.donor_profiles SET full_name = 'Ali Khan', care_of = 'Father' WHERE id = v_p2;
    RAISE EXCEPTION 'Assertion Failed: the index let a direct duplicate update through';
  EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
  END;
  PERFORM public._t_eq('direct update hit the person index', v_constraint, 'uq_donor_profiles_login_person');

  -- ===== 7. the backfill: existing violators are fixed so the index can be built =====
  DROP INDEX public.uq_donor_profiles_login_person;

  -- login C: one oldest profile, two newer duplicates, and a profile already called 'Cuz (2)' (the suffix must skip it)
  INSERT INTO public.donor_profiles (account_id, full_name, care_of, created_at) VALUES
    (v_c, 'Dup D', 'Cuz',     v_t0),
    (v_c, 'Dup D', 'cuz',     v_t0 + interval '1 second'),
    (v_c, 'Dup D', 'Cuz ',    v_t0 + interval '2 seconds'),
    (v_c, 'Dup D', 'Cuz (2)', v_t0 + interval '3 seconds');
  -- login B: blank C/o twice, and a 100-character C/o twice
  INSERT INTO public.donor_profiles (account_id, full_name, care_of, created_at) VALUES
    (v_b, 'Blank E', NULL, v_t0),
    (v_b, 'Blank E', NULL, v_t0 + interval '1 second'),
    (v_b, 'Long F', repeat('x', 100), v_t0),
    (v_b, 'Long F', repeat('x', 100), v_t0 + interval '1 second');

  v_changed := public._dedupe_donor_profiles();
  PERFORM public._t_eq('backfill changed exactly the newer duplicates', v_changed, 4);
  PERFORM public._t_eq('oldest kept, suffix skips a taken number',
    (SELECT array_agg(care_of ORDER BY created_at) FROM public.donor_profiles WHERE account_id = v_c AND full_name = 'Dup D'),
    ARRAY['Cuz', 'cuz (3)', 'Cuz  (4)', 'Cuz (2)']);
  PERFORM public._t_eq('blank C/o gets (2)',
    (SELECT array_agg(care_of ORDER BY created_at) FROM public.donor_profiles WHERE account_id = v_b AND full_name = 'Blank E'),
    ARRAY[NULL, '(2)']::text[]);
  SELECT max(char_length(care_of)) INTO v_n FROM public.donor_profiles WHERE account_id = v_b AND full_name = 'Long F';
  PERFORM public._t_eq('a 100-character C/o stays within 100 after the suffix', v_n, 100);
  PERFORM public._t_eq('the long one is cut, then suffixed',
    (SELECT care_of FROM public.donor_profiles WHERE account_id = v_b AND full_name = 'Long F' ORDER BY created_at DESC LIMIT 1),
    repeat('x', 96) || ' (2)');
  SELECT count(*) INTO v_n FROM public.audit_logs WHERE action = 'DEDUPLICATE_PROFILE_BACKFILL';
  PERFORM public._t_eq('one audit row per changed profile', v_n, 4);
  PERFORM public._t_eq('the audit row keeps old and new C/o',
    (SELECT details->>'old_care_of' || ' -> ' || (details->>'new_care_of')
       FROM public.audit_logs WHERE action = 'DEDUPLICATE_PROFILE_BACKFILL'
        AND details->>'new_care_of' = 'cuz (3)'),
    'cuz -> cuz (3)');
  PERFORM public._t_eq('a second run finds nothing', public._dedupe_donor_profiles(), 0);

  -- with the violators fixed the index can be built (same definition as the migration)
  CREATE UNIQUE INDEX uq_donor_profiles_login_person
    ON public.donor_profiles (account_id, public.normalize_person_text(full_name), public.normalize_person_text(care_of))
    WHERE account_id IS NOT NULL;
  PERFORM public._t_eq('index exists again',
    (SELECT count(*) FROM pg_indexes WHERE indexname = 'uq_donor_profiles_login_person')::int, 1);

  -- ===== 8. the two new functions are internal =====
  PERFORM public._t_as(v_a);
  PERFORM public._t_expect_denied($q$SELECT public.normalize_person_text('x')$q$);
  PERFORM public._t_expect_denied($q$SELECT public._dedupe_donor_profiles()$q$);
  PERFORM public._t_as(NULL, 'anon');
  PERFORM public._t_expect_denied($q$SELECT public.normalize_person_text('x')$q$);
  PERFORM public._t_expect_denied($q$SELECT public._dedupe_donor_profiles()$q$);

  RAISE NOTICE 'Test Suite 22: duplicate family-member prevention PASSED.';
END;
$$;

ROLLBACK;
