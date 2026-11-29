-- Duplicate family-member prevention.
--
-- Rule: within ONE login (donor_profiles.account_id), a profile is a duplicate when its normalized full name AND its
-- normalized "care of" are both equal to another profile of that login. The same name with a different C/o is allowed;
-- a blank C/o equals a blank C/o. Deactivated profiles COUNT (they are still that person and can be reactivated, so
-- counting them keeps reactivation conflict-free). Released profiles have account_id NULL and are not counted, so the
-- real owner of a released number can register again.
--
-- Normalization (normalize_person_text, IMMUTABLE so it can back a unique index):
--   1. Unicode NFKC (folds full-width letters, non-breaking spaces, ligatures), then lower().
--   2. delete zero-width characters U+200B..U+200D and U+FEFF (Malayalam chillu letters are sometimes typed with a
--      joiner; two spellings of the same name must not slip through).
--   3. delete dots, apostrophes and quotes ("M.P. Ali" = "MP Ali", "D'Souza" = "DSouza").
--   4. turn - _ , / ( ) : ; into a space ("Abdul-Rahman" = "Abdul Rahman", "Ali (Father)" = "Ali Father").
--   5. collapse whitespace and trim.
-- Deliberately NOT "remove everything that is not a letter or digit": depending on the locale that would also delete
-- Malayalam combining vowel signs and make different names look equal. Scripts without case (Malayalam, Arabic)
-- compare exactly after steps 1 and 2. All functions used are IMMUTABLE on Postgres 15 and 17 (checked in pg_proc).
--
-- Enforced three ways: a check in register_donor_profile, a check in update_donor_profile_details, and a unique index
-- as the race-proof backstop (an add racing an edit of another profile cannot both win). Any existing violators are
-- fixed first (the newer profile gets " (2)", " (3)" ... added to its C/o, one audit row each), so the index cannot fail.

-- ==============================================================================
-- 1. normalize_person_text (internal)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.normalize_person_text(p_text text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path = pg_catalog, pg_temp
AS $$
  SELECT btrim(
    regexp_replace(
      regexp_replace(
        regexp_replace(
          regexp_replace(
            lower(normalize(COALESCE(p_text, ''), NFKC)),
            '[\u200B-\u200D\uFEFF]', '', 'g'),
          '[.''\u2019\u2018`"\u201C\u201D]', '', 'g'),
        '[-_,/():;]', ' ', 'g'),
      '\s+', ' ', 'g'));
$$;

REVOKE ALL ON FUNCTION public.normalize_person_text(text) FROM PUBLIC, anon, authenticated;

-- ==============================================================================
-- 2. _dedupe_donor_profiles (internal): fix existing violators, returns how many profiles it changed
-- ==============================================================================
-- Keeps the OLDEST profile of each group as it is; every newer one gets ' (2)', ' (3)' ... added to its C/o (the
-- first number whose result is free, cut to fit the 100-character limit) and one audit row. Idempotent: a second
-- call finds nothing. Kept as a function so test 22 can run it against deliberately violating rows.
CREATE OR REPLACE FUNCTION public._dedupe_donor_profiles()
RETURNS int
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  r record;
  v_n int;
  v_suffix text;
  v_new text;
  v_changed int := 0;
BEGIN
  FOR r IN
    SELECT k.id, k.account_id, k.full_name, k.care_of, k.rn
    FROM (
      SELECT dp.id, dp.account_id, dp.full_name, dp.care_of, dp.created_at,
             row_number() OVER (
               PARTITION BY dp.account_id, public.normalize_person_text(dp.full_name), public.normalize_person_text(dp.care_of)
               ORDER BY dp.created_at, dp.id
             ) AS rn
      FROM public.donor_profiles dp
      WHERE dp.account_id IS NOT NULL
    ) k
    WHERE k.rn > 1
    ORDER BY k.account_id, k.created_at, k.id
  LOOP
    v_n := r.rn;
    LOOP
      v_suffix := ' (' || v_n || ')';
      v_new := btrim(left(COALESCE(r.care_of, ''), 100 - char_length(v_suffix)) || v_suffix);
      EXIT WHEN NOT EXISTS (
        SELECT 1 FROM public.donor_profiles o
        WHERE o.account_id = r.account_id AND o.id <> r.id
          AND public.normalize_person_text(o.full_name) = public.normalize_person_text(r.full_name)
          AND public.normalize_person_text(o.care_of) = public.normalize_person_text(v_new)
      );
      v_n := v_n + 1;
    END LOOP;

    UPDATE public.donor_profiles SET care_of = v_new, updated_at = now() WHERE id = r.id;

    INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
    VALUES (NULL, 'DEDUPLICATE_PROFILE_BACKFILL', 'DONOR_PROFILE', r.id::text,
            jsonb_build_object('old_care_of', r.care_of, 'new_care_of', v_new,
                               'reason', 'same name and care of as an older profile of the same login'));
    v_changed := v_changed + 1;
  END LOOP;

  RETURN v_changed;
END;
$$;

REVOKE ALL ON FUNCTION public._dedupe_donor_profiles() FROM PUBLIC, anon, authenticated;

-- Run it now, before the unique index exists (no-op when there is nothing to fix)
DO $$
DECLARE v_changed int := public._dedupe_donor_profiles();
BEGIN
  RAISE NOTICE 'duplicate family-member backfill: % profile(s) changed', v_changed;
END;
$$;

-- ==============================================================================
-- 3. The unique index (the race-proof backstop)
-- ==============================================================================
CREATE UNIQUE INDEX IF NOT EXISTS uq_donor_profiles_login_person
  ON public.donor_profiles (account_id, public.normalize_person_text(full_name), public.normalize_person_text(care_of))
  WHERE account_id IS NOT NULL;

-- ==============================================================================
-- 4. register_donor_profile: identical to 20261122000003 plus the duplicate check
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.register_donor_profile(
  p_full_name text,
  p_care_of text,
  p_phone_number text,
  p_shares_count int,
  p_commitment_accepted boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_name text := trim(COALESCE(p_full_name, ''));
  v_phone text := NULLIF(trim(COALESCE(p_phone_number, '')), '');
  v_care_of text := NULLIF(trim(COALESCE(p_care_of, '')), '');
  v_cycle text := public.current_cycle_id();
  v_remaining int;
  v_next_remaining int;
  v_profile_count int;
  v_profile_id uuid;
  v_commitment_id uuid;
  v_constraint text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;
  -- A released login (auth user soft-deleted) or a banned one cannot register, even with a token issued earlier
  IF NOT public._account_is_usable(auth.uid()) THEN
    RAISE EXCEPTION 'This login is no longer active. Please contact the Trust office.';
  END IF;
  IF char_length(v_name) < 2 THEN
    RAISE EXCEPTION 'Name must be at least 2 characters.';
  END IF;
  -- Same bounds as the client validators (name 2 to 100, C/o up to 100 characters, counted in characters)
  IF char_length(v_name) > 100 THEN
    RAISE EXCEPTION 'Name must be at most 100 characters.';
  END IF;
  IF v_care_of IS NOT NULL AND char_length(v_care_of) > 100 THEN
    RAISE EXCEPTION 'Care of must be at most 100 characters.';
  END IF;
  IF p_shares_count IS NULL OR p_shares_count < 1 OR p_shares_count > 4000 THEN
    RAISE EXCEPTION 'Shares count must be between 1 and 4,000.';
  END IF;
  IF p_commitment_accepted IS NOT TRUE THEN
    RAISE EXCEPTION 'You must accept the monthly commitment.';
  END IF;
  IF v_phone IS NOT NULL AND v_phone !~ '^\+?[0-9]{10,15}$' THEN
    RAISE EXCEPTION 'Invalid phone number format.';
  END IF;

  PERFORM public.lock_campaign();

  SELECT count(*)::int INTO v_profile_count
  FROM public.donor_profiles
  WHERE account_id = auth.uid();
  IF v_profile_count >= 10 THEN
    RAISE EXCEPTION 'Profile limit reached: at most 10 donor profiles per login.';
  END IF;

  -- Same login, same person: normalized name AND normalized C/o both equal to another profile of this login
  -- (deactivated profiles count). The unique index below is the backstop for a concurrent edit.
  IF EXISTS (
    SELECT 1 FROM public.donor_profiles dp
    WHERE dp.account_id = auth.uid()
      AND public.normalize_person_text(dp.full_name) = public.normalize_person_text(v_name)
      AND public.normalize_person_text(dp.care_of) = public.normalize_person_text(v_care_of)
  ) THEN
    RAISE EXCEPTION 'This family member is already on your login.';
  END IF;

  v_remaining := public.campaign_remaining_shares(false);
  IF p_shares_count > v_remaining THEN
    RAISE EXCEPTION 'Not enough shares available. Remaining: %.', v_remaining;
  END IF;

  v_next_remaining := public.campaign_remaining_shares(true);
  IF p_shares_count > v_next_remaining THEN
    RAISE EXCEPTION 'Not enough shares available for next month. Remaining: %.', v_next_remaining;
  END IF;

  BEGIN
    INSERT INTO public.donor_profiles (account_id, full_name, care_of, phone_number)
    VALUES (auth.uid(), v_name, v_care_of, v_phone)
    RETURNING id INTO v_profile_id;
  EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
    IF v_constraint = 'uq_donor_profiles_login_person' THEN
      RAISE EXCEPTION 'This family member is already on your login.';
    END IF;
    RAISE;
  END;

  INSERT INTO public.commitments (donor_profile_id, shares_count, status, start_cycle_id)
  VALUES (v_profile_id, p_shares_count, 'ACTIVE', v_cycle)
  RETURNING id INTO v_commitment_id;

  -- Current cycle already initialized: add this profile's snapshot (insert only)
  IF EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = v_cycle AND initialization_status = 'INITIALIZED'
  ) THEN
    INSERT INTO public.cycle_commitments (cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount)
    VALUES (v_cycle, v_profile_id, v_commitment_id, p_shares_count, (p_shares_count * 250.00)::numeric(12,2));
  END IF;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'REGISTER_DONOR_PROFILE', 'DONOR_PROFILE', v_profile_id::text,
          jsonb_build_object('shares', p_shares_count, 'commitment_id', v_commitment_id));

  RETURN jsonb_build_object('success', true, 'profile_id', v_profile_id, 'commitment_id', v_commitment_id);
END;
$$;

REVOKE ALL ON FUNCTION public.register_donor_profile(text, text, text, int, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_donor_profile(text, text, text, int, boolean) TO authenticated;

-- ==============================================================================
-- 5. update_donor_profile_details: identical to 20261121000002 plus the duplicate check
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.update_donor_profile_details(
  p_profile_id uuid,
  p_full_name text,
  p_care_of text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_name text := trim(COALESCE(p_full_name, ''));
  v_care_of text := NULLIF(trim(COALESCE(p_care_of, '')), '');
  v_profile public.donor_profiles%ROWTYPE;
  v_constraint text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;
  IF char_length(v_name) < 2 THEN
    RAISE EXCEPTION 'Name must be at least 2 characters.';
  END IF;
  IF char_length(v_name) > 100 THEN
    RAISE EXCEPTION 'Name must be at most 100 characters.';
  END IF;
  IF v_care_of IS NOT NULL AND char_length(v_care_of) > 100 THEN
    RAISE EXCEPTION 'Care of must be at most 100 characters.';
  END IF;

  SELECT * INTO v_profile
  FROM public.donor_profiles
  WHERE id = p_profile_id AND account_id = auth.uid()
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profile not found or unauthorized.';
  END IF;

  IF v_profile.full_name IS NOT DISTINCT FROM v_name AND v_profile.care_of IS NOT DISTINCT FROM v_care_of THEN
    RETURN jsonb_build_object('success', true, 'profile_id', p_profile_id, 'changed', false);
  END IF;

  -- Same login, same person as ANOTHER profile (this profile itself is excluded, so changing only the case or the
  -- spacing of its own name is fine). Deactivated profiles count.
  IF EXISTS (
    SELECT 1 FROM public.donor_profiles dp
    WHERE dp.account_id = auth.uid() AND dp.id <> p_profile_id
      AND public.normalize_person_text(dp.full_name) = public.normalize_person_text(v_name)
      AND public.normalize_person_text(dp.care_of) = public.normalize_person_text(v_care_of)
  ) THEN
    RAISE EXCEPTION 'This family member is already on your login.';
  END IF;

  BEGIN
    UPDATE public.donor_profiles
    SET full_name = v_name, care_of = v_care_of, updated_at = now()
    WHERE id = p_profile_id;
  EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
    IF v_constraint = 'uq_donor_profiles_login_person' THEN
      RAISE EXCEPTION 'This family member is already on your login.';
    END IF;
    RAISE;
  END;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'UPDATE_DONOR_PROFILE_DETAILS', 'DONOR_PROFILE', p_profile_id::text,
          jsonb_build_object('old_name', v_profile.full_name, 'new_name', v_name,
                             'old_care_of', v_profile.care_of, 'new_care_of', v_care_of));

  RETURN jsonb_build_object('success', true, 'profile_id', p_profile_id, 'changed', true);
END;
$$;

REVOKE ALL ON FUNCTION public.update_donor_profile_details(uuid, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_donor_profile_details(uuid, text, text) TO authenticated;
