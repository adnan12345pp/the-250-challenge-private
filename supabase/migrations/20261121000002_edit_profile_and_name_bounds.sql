-- Edit profile (name and C/o) for the account owner, and the same length bounds everywhere.
--
--  * register_donor_profile: identical to 20261118000001 plus a maximum of 100 characters for the name and for C/o
--    (it only had a minimum of 2 for the name). These are the bounds of the client validators
--    (src/features/auth/validation.ts: MIN_NAME_LENGTH 2, MAX_NAME_LENGTH 100, MAX_CARE_OF_LENGTH 100).
--  * update_donor_profile_details: new, owner only. Name and C/o only: phone_number and payment_ref are not parameters
--    and cannot change through it. The legacy update_donor_profile(id, name, phone) stays admin-only.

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
  v_allocated int;
  v_next_allocated int;
  v_profile_count int;
  v_profile_id uuid;
  v_commitment_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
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

  v_allocated := public.allocated_shares();
  IF v_allocated + p_shares_count > 4000 THEN
    RAISE EXCEPTION 'Not enough shares available. Remaining: %.', (4000 - v_allocated);
  END IF;

  v_next_allocated := public.next_allocated_shares();
  IF v_next_allocated + p_shares_count > 4000 THEN
    RAISE EXCEPTION 'Not enough shares available for next month. Remaining: %.', GREATEST(4000 - v_next_allocated, 0);
  END IF;

  INSERT INTO public.donor_profiles (account_id, full_name, care_of, phone_number)
  VALUES (auth.uid(), v_name, v_care_of, v_phone)
  RETURNING id INTO v_profile_id;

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
-- update_donor_profile_details(profile, name, care_of): the signed-in owner edits name and C/o.
--   * owner only (account_id = auth.uid()); the admin gets "not found" like anyone else
--   * name 2 to 100 characters, C/o up to 100 (blank becomes NULL), same messages as register_donor_profile
--   * works for deactivated profiles too
--   * writes an audit row with the old and new values, only when something changed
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

  UPDATE public.donor_profiles
  SET full_name = v_name, care_of = v_care_of, updated_at = now()
  WHERE id = p_profile_id;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'UPDATE_DONOR_PROFILE_DETAILS', 'DONOR_PROFILE', p_profile_id::text,
          jsonb_build_object('old_name', v_profile.full_name, 'new_name', v_name,
                             'old_care_of', v_profile.care_of, 'new_care_of', v_care_of));

  RETURN jsonb_build_object('success', true, 'profile_id', p_profile_id, 'changed', true);
END;
$$;

REVOKE ALL ON FUNCTION public.update_donor_profile_details(uuid, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_donor_profile_details(uuid, text, text) TO authenticated;
