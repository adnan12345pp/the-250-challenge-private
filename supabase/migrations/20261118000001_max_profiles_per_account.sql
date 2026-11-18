-- Max 10 donor profiles per login (account_id), enforced in register_donor_profile.
-- Everything else in the function is unchanged from 20261111000001.
-- The count includes deactivated profiles, and runs under the campaign lock so two parallel
-- registrations by the same login cannot both pass.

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
