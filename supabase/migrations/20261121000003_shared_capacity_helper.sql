-- One capacity formula for the public figure and the gates.
--
-- Problem: get_public_campaign_stats computed shares_remaining from the cycle snapshot (a profile deactivated
-- mid-month still counted, so the figure could go negative), while register_donor_profile, reactivate_donor_profile
-- and request_share_change used allocated_shares() / next_allocated_shares() (active profiles only).
--
-- Now: campaign_remaining_shares(p_next) is the only place that turns "allocated" into "remaining"
-- (this month, or next month with queued changes), clamped at 0. The gates and the public figure call it.
--   * public shares_remaining = LEAST(this month, next month): what a new profile can really register today
--   * register / reactivate: this-month check, then next-month check (as before, same messages)
--   * request_share_change: the increase check uses this month; the queued branch uses next month
-- The other public stats (shares_taken = the month's snapshot, participants, target, max) are unchanged.
-- The cap stays the constant 4000, as in the gates before.

CREATE OR REPLACE FUNCTION public.campaign_remaining_shares(p_next boolean DEFAULT false)
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT GREATEST(
    4000 - CASE WHEN p_next THEN public.next_allocated_shares() ELSE public.allocated_shares() END,
    0
  )::int;
$$;

REVOKE ALL ON FUNCTION public.campaign_remaining_shares(boolean) FROM PUBLIC, anon, authenticated;

-- ==============================================================================
-- register_donor_profile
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

  v_remaining := public.campaign_remaining_shares(false);
  IF p_shares_count > v_remaining THEN
    RAISE EXCEPTION 'Not enough shares available. Remaining: %.', v_remaining;
  END IF;

  v_next_remaining := public.campaign_remaining_shares(true);
  IF p_shares_count > v_next_remaining THEN
    RAISE EXCEPTION 'Not enough shares available for next month. Remaining: %.', v_next_remaining;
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
-- reactivate_donor_profile
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.reactivate_donor_profile(p_profile_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_profile public.donor_profiles%ROWTYPE;
  v_comm public.commitments%ROWTYPE;
  v_cycle text := public.current_cycle_id();
  v_remaining int;
  v_next_remaining int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  PERFORM public.lock_campaign();

  SELECT * INTO v_profile
  FROM public.donor_profiles
  WHERE id = p_profile_id AND account_id = auth.uid()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profile not found or unauthorized.';
  END IF;

  IF v_profile.is_active AND v_profile.deactivated_from_cycle IS NULL THEN
    RAISE EXCEPTION 'This profile is already active.';
  END IF;

  -- Deactivation only scheduled (still active this month): just cancel it
  IF v_profile.is_active THEN
    UPDATE public.donor_profiles
    SET deactivated_from_cycle = NULL, updated_at = now()
    WHERE id = p_profile_id;

    INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'CANCEL_SCHEDULED_DEACTIVATION', 'DONOR_PROFILE', p_profile_id::text, '{}'::jsonb);

    RETURN jsonb_build_object('success', true, 'status', 'SCHEDULED_DEACTIVATION_CANCELLED');
  END IF;

  -- Fully deactivated: capacity check (this month and next month), then reactivate
  SELECT * INTO v_comm
  FROM public.commitments
  WHERE donor_profile_id = p_profile_id AND status = 'ACTIVE';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No commitment found for this profile.';
  END IF;

  v_remaining := public.campaign_remaining_shares(false);
  IF v_comm.shares_count > v_remaining THEN
    RAISE EXCEPTION 'Not enough shares available to reactivate. Needed: %, remaining: %.',
                    v_comm.shares_count, v_remaining;
  END IF;

  v_next_remaining := public.campaign_remaining_shares(true);
  IF COALESCE(v_comm.next_shares_count, v_comm.shares_count) > v_next_remaining THEN
    RAISE EXCEPTION 'Not enough shares available for next month. Remaining: %.', v_next_remaining;
  END IF;

  UPDATE public.donor_profiles
  SET is_active = true, deactivated_from_cycle = NULL, updated_at = now()
  WHERE id = p_profile_id;

  -- Insert-only: existing snapshots are never touched
  IF EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = v_cycle AND initialization_status = 'INITIALIZED'
  ) THEN
    INSERT INTO public.cycle_commitments (cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount)
    VALUES (v_cycle, p_profile_id, v_comm.id, v_comm.shares_count, (v_comm.shares_count * 250.00)::numeric(12,2))
    ON CONFLICT (cycle_id, donor_profile_id) DO NOTHING;
  END IF;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'REACTIVATE_DONOR_PROFILE', 'DONOR_PROFILE', p_profile_id::text,
          jsonb_build_object('effective_cycle', v_cycle, 'shares', v_comm.shares_count));

  RETURN jsonb_build_object('success', true, 'status', 'REACTIVATED', 'effective_cycle', v_cycle);
END;
$$;

REVOKE ALL ON FUNCTION public.reactivate_donor_profile(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reactivate_donor_profile(uuid) TO authenticated;

-- ==============================================================================
-- request_share_change
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.request_share_change(p_profile_id uuid, p_new_shares int)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_c text := public.current_cycle_id();
  v_n text := public.next_cycle_id();
  v_profile public.donor_profiles%ROWTYPE;
  v_comm public.commitments%ROWTYPE;
  v_delta int;
  v_remaining int;
  v_own_next int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;
  IF p_new_shares IS NULL OR p_new_shares < 1 OR p_new_shares > 4000 THEN
    RAISE EXCEPTION 'Shares count must be between 1 and 4,000.';
  END IF;

  PERFORM public.lock_campaign();

  -- Row lock also serializes against submit_payment_claim (FOR SHARE on the profile)
  SELECT * INTO v_profile
  FROM public.donor_profiles
  WHERE id = p_profile_id AND account_id = auth.uid()
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profile not found or unauthorized.';
  END IF;
  IF NOT v_profile.is_active THEN
    RAISE EXCEPTION 'This profile is not active.';
  END IF;

  SELECT * INTO v_comm
  FROM public.commitments
  WHERE donor_profile_id = p_profile_id AND status = 'ACTIVE'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No commitment found for this profile.';
  END IF;

  -- Same value, nothing queued: nothing to do
  IF p_new_shares = v_comm.shares_count AND v_comm.next_shares_count IS NULL THEN
    RETURN jsonb_build_object(
      'success', true, 'status', 'NO_CHANGE', 'effective_cycle', NULL,
      'shares_now', v_comm.shares_count, 'shares_next', NULL
    );
  END IF;

  -- Same value as today with a queued change: clear the queue
  IF p_new_shares = v_comm.shares_count THEN
    UPDATE public.commitments SET next_shares_count = NULL WHERE id = v_comm.id;

    INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'REQUEST_SHARE_CHANGE', 'DONOR_PROFILE', p_profile_id::text,
            jsonb_build_object('status', 'SCHEDULED', 'effective_cycle', v_n,
                               'previous_shares', v_comm.shares_count, 'new_shares', p_new_shares,
                               'queue_cleared', true));

    RETURN jsonb_build_object(
      'success', true, 'status', 'SCHEDULED', 'effective_cycle', v_n,
      'shares_now', v_comm.shares_count, 'shares_next', NULL
    );
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.payment_claims
    WHERE donor_profile_id = p_profile_id AND cycle_id = v_c AND status IN ('PENDING', 'VERIFIED')
  ) THEN
    -- ===== Effective now: adjust the current cycle =====
    IF NOT EXISTS (
      SELECT 1 FROM public.campaign_cycles WHERE id = v_c AND initialization_status = 'INITIALIZED'
    ) THEN
      RAISE EXCEPTION 'Cycle % is not initialized yet. Share changes are not possible until it is.', v_c;
    END IF;

    v_delta := p_new_shares - v_comm.shares_count;
    IF v_delta > 0 THEN
      v_remaining := public.campaign_remaining_shares(false);
      IF v_delta > v_remaining THEN
        IF v_remaining <= 0 THEN
          RAISE EXCEPTION 'All 4,000 shares are already committed. Increase is not possible right now.';
        END IF;
        RAISE EXCEPTION 'Not enough shares available. Remaining: %.', v_remaining;
      END IF;
    END IF;

    UPDATE public.commitments
    SET shares_count = p_new_shares, next_shares_count = NULL
    WHERE id = v_comm.id;

    INSERT INTO public.cycle_share_adjustments
      (cycle_id, donor_profile_id, previous_shares, new_shares, adjusted_amount, created_by)
    VALUES
      (v_c, p_profile_id, v_comm.shares_count, p_new_shares, (p_new_shares * 250.00)::numeric(12,2), auth.uid());

    INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'REQUEST_SHARE_CHANGE', 'DONOR_PROFILE', p_profile_id::text,
            jsonb_build_object('status', 'APPLIED', 'effective_cycle', v_c,
                               'previous_shares', v_comm.shares_count, 'new_shares', p_new_shares));

    RETURN jsonb_build_object(
      'success', true, 'status', 'APPLIED', 'effective_cycle', v_c,
      'shares_now', p_new_shares, 'shares_next', NULL
    );
  ELSE
    -- ===== Claim exists for this month: queue for next month =====
    -- Free next-month shares (this profile's own next amount is counted in it, so it can be given back)
    v_own_next := COALESCE(v_comm.next_shares_count, v_comm.shares_count);
    v_remaining := public.campaign_remaining_shares(true);

    IF p_new_shares > v_remaining + v_own_next THEN
      IF v_remaining = 0 THEN
        RAISE EXCEPTION 'All 4,000 shares are already committed for next month. Increase is not possible right now.';
      END IF;
      RAISE EXCEPTION 'Not enough shares available for next month. Remaining: %.', v_remaining;
    END IF;

    UPDATE public.commitments SET next_shares_count = p_new_shares WHERE id = v_comm.id;

    INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'REQUEST_SHARE_CHANGE', 'DONOR_PROFILE', p_profile_id::text,
            jsonb_build_object('status', 'SCHEDULED', 'effective_cycle', v_n,
                               'previous_shares', v_comm.shares_count, 'new_shares', p_new_shares));

    RETURN jsonb_build_object(
      'success', true, 'status', 'SCHEDULED', 'effective_cycle', v_n,
      'shares_now', v_comm.shares_count, 'shares_next', p_new_shares
    );
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.request_share_change(uuid, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_share_change(uuid, int) TO authenticated;

-- ==============================================================================
-- get_public_campaign_stats
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.get_public_campaign_stats()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_info public.campaign_info%ROWTYPE;
  v_cycle text := public.current_cycle_id();
  v_taken int;
  v_participants int;
BEGIN
  SELECT * INTO v_info FROM public.campaign_info WHERE key = 'main_campaign';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Campaign info is not configured.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = v_cycle AND initialization_status = 'INITIALIZED'
  ) THEN
    SELECT COALESCE(sum(e.eff_shares), 0)::int INTO v_taken
    FROM public.cycle_commitments cc
    CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
    WHERE cc.cycle_id = v_cycle;
  ELSE
    v_taken := public.allocated_shares();
  END IF;

  SELECT count(*)::int INTO v_participants
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE c.status = 'ACTIVE' AND dp.is_active = true;

  RETURN jsonb_build_object(
    'trust_name', v_info.trust_name,
    'target_monthly_amount', v_info.target_monthly_amount,
    'max_shares', v_info.max_shares,
    'shares_taken', v_taken,
    -- real capacity, same formula as the gates (never negative): what a new profile can register today
    'shares_remaining', LEAST(public.campaign_remaining_shares(false), public.campaign_remaining_shares(true)),
    'total_participants', v_participants
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_campaign_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_campaign_stats() TO anon, authenticated;
