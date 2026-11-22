-- Release login: free a number held by a fake or mistaken login so the real owner can register.
--
-- Design (decisions doc items 18, 21): "release, not delete". Nothing financial is erased.
--   * admin_login_impact(profile)      read-only summary of what a release would touch (admin RPC).
--   * release_login_core(profile, override, actor)   internal, service_role only, one transaction under
--       lock_campaign(): refuses while any claim of the login is PENDING; refuses a login with verified payments
--       unless the override flag is passed (recorded in the audit row); deactivates ALL profiles of the login now,
--       ends their commitments (the shares come back; cycle snapshots are never touched), sets account_id to NULL,
--       writes one ADMIN_RELEASE_LOGIN audit row. A second call returns ALREADY_RELEASED (the audit row keeps the
--       account id, so a retry after a failed auth step can still find the login to close).
--   * _account_is_usable(uid) + a guard in register_donor_profile: a login whose auth user is soft-deleted or banned
--       cannot register a profile, even with a token issued before the release (tokens live up to an hour).
-- The Edge Function admin-release-login calls the core first and then soft-deletes the auth user.

-- ==============================================================================
-- 1. _account_is_usable: is this login still allowed to act? (internal)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public._account_is_usable(p_uid uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM auth.users u
    WHERE u.id = p_uid
      AND u.deleted_at IS NULL
      AND (u.banned_until IS NULL OR u.banned_until <= now())
  );
$$;

REVOKE ALL ON FUNCTION public._account_is_usable(uuid) FROM PUBLIC, anon, authenticated;

-- ==============================================================================
-- 2. register_donor_profile: identical to 20261121000003 plus the login guard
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
-- 3. admin_login_impact: what releasing the login of this profile would touch
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.admin_login_impact(p_profile_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_account uuid;
  v_phone text;
  v_created timestamptz;
  v_last timestamptz;
  v_profiles jsonb;
  v_counts jsonb;
  v_vcount int;
  v_vtotal numeric(12,2);
  v_shares int;
  v_pending int;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_profile_id IS NULL THEN
    RAISE EXCEPTION 'Donor profile ID is required.';
  END IF;

  SELECT dp.account_id INTO v_account FROM public.donor_profiles dp WHERE dp.id = p_profile_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Donor profile not found.';
  END IF;

  -- A profile without a login has nothing to release (it may already have been released)
  IF v_account IS NULL THEN
    RETURN jsonb_build_object(
      'has_login', false, 'login_phone', NULL, 'login_phone_masked', NULL, 'login_created_at', NULL,
      'last_sign_in_at', NULL, 'profiles', '[]'::jsonb,
      'claim_counts', jsonb_build_object('PENDING', 0, 'VERIFIED', 0, 'REJECTED', 0, 'REVERSED', 0),
      'verified_count', 0, 'verified_total', 0, 'active_shares', 0, 'can_release', false, 'needs_override', false
    );
  END IF;

  SELECT u.phone, u.created_at, u.last_sign_in_at INTO v_phone, v_created, v_last
  FROM auth.users u WHERE u.id = v_account;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'profile_id', dp.id,
           'full_name', dp.full_name,
           'care_of', dp.care_of,
           'status', CASE
                       WHEN NOT dp.is_active THEN 'DEACTIVATED'
                       WHEN dp.deactivated_from_cycle IS NOT NULL THEN 'DEACTIVATION_SCHEDULED'
                       ELSE 'ACTIVE'
                     END,
           'shares', c.shares_count
         ) ORDER BY dp.created_at, dp.id), '[]'::jsonb)
  INTO v_profiles
  FROM public.donor_profiles dp
  LEFT JOIN public.commitments c ON c.donor_profile_id = dp.id AND c.status = 'ACTIVE'
  WHERE dp.account_id = v_account;

  SELECT jsonb_build_object(
           'PENDING', count(*) FILTER (WHERE pc.status = 'PENDING'),
           'VERIFIED', count(*) FILTER (WHERE pc.status = 'VERIFIED'),
           'REJECTED', count(*) FILTER (WHERE pc.status = 'REJECTED'),
           'REVERSED', count(*) FILTER (WHERE pc.status = 'REVERSED')
         ),
         count(*) FILTER (WHERE pc.status = 'PENDING')
  INTO v_counts, v_pending
  FROM public.payment_claims pc
  JOIN public.donor_profiles dp ON dp.id = pc.donor_profile_id
  WHERE dp.account_id = v_account;

  SELECT count(*), COALESCE(sum(vp.verified_amount), 0)::numeric(12,2)
  INTO v_vcount, v_vtotal
  FROM public.verified_payments vp
  JOIN public.donor_profiles dp ON dp.id = vp.donor_profile_id
  WHERE dp.account_id = v_account AND vp.status = 'ACTIVE';

  SELECT COALESCE(sum(c.shares_count), 0)::int INTO v_shares
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE dp.account_id = v_account AND dp.is_active = true AND c.status = 'ACTIVE';

  RETURN jsonb_build_object(
    'has_login', true,
    'login_phone', CASE WHEN v_phone IS NULL THEN NULL ELSE '+' || v_phone END,
    'login_phone_masked', CASE WHEN v_phone IS NULL THEN NULL
                               ELSE '+' || repeat('*', GREATEST(length(v_phone) - 4, 0)) || right(v_phone, 4) END,
    'login_created_at', v_created,
    'last_sign_in_at', v_last,
    'profiles', v_profiles,
    'claim_counts', v_counts,
    'verified_count', v_vcount,
    'verified_total', v_vtotal,
    'active_shares', v_shares,
    'can_release', v_pending = 0,
    'needs_override', v_vcount > 0
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_login_impact(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_login_impact(uuid) TO authenticated, service_role;

-- ==============================================================================
-- 4. release_login_core (internal: service_role only; the Edge Function calls it)
-- ==============================================================================
-- Every refusal carries a HINT with a stable code for the Edge Function:
--   invalid_profile_id, profile_not_found, profile_has_no_login, pending_claim, needs_override.
CREATE OR REPLACE FUNCTION public.release_login_core(
  p_profile_id uuid,
  p_override boolean DEFAULT false,
  p_actor uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := public.current_cycle_id();
  v_account uuid;
  v_prev text;
  v_ids uuid[];
  v_pending int;
  v_vcount int;
  v_vtotal numeric(12,2);
  v_freed int;
  v_phone text;
  v_masked text;
BEGIN
  IF p_profile_id IS NULL THEN
    RAISE EXCEPTION 'Donor profile ID is required.' USING HINT = 'invalid_profile_id';
  END IF;

  -- Same lock as registrations and share changes: capacity and the release cannot interleave
  PERFORM public.lock_campaign();

  SELECT dp.account_id INTO v_account FROM public.donor_profiles dp WHERE dp.id = p_profile_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Donor profile not found.' USING HINT = 'profile_not_found';
  END IF;

  -- No login any more: already released (the audit row remembers the account) or never had one
  IF v_account IS NULL THEN
    SELECT a.target_id INTO v_prev
    FROM public.audit_logs a
    WHERE a.action = 'ADMIN_RELEASE_LOGIN' AND a.details -> 'profile_ids' ? p_profile_id::text
    ORDER BY a.created_at DESC
    LIMIT 1;
    IF v_prev IS NULL THEN
      RAISE EXCEPTION 'This profile has no login to release.' USING HINT = 'profile_has_no_login';
    END IF;
    RETURN jsonb_build_object('success', true, 'status', 'ALREADY_RELEASED', 'account_id', v_prev,
                              'released_profiles', 0, 'freed_shares', 0);
  END IF;

  PERFORM 1 FROM public.donor_profiles WHERE account_id = v_account FOR UPDATE;
  SELECT array_agg(dp.id) INTO v_ids FROM public.donor_profiles dp WHERE dp.account_id = v_account;

  SELECT count(*) INTO v_pending
  FROM public.payment_claims pc WHERE pc.donor_profile_id = ANY(v_ids) AND pc.status = 'PENDING';
  IF v_pending > 0 THEN
    RAISE EXCEPTION 'A payment claim of this login is waiting for review. Verify or reject it first.'
      USING HINT = 'pending_claim';
  END IF;

  SELECT count(*), COALESCE(sum(vp.verified_amount), 0)::numeric(12,2) INTO v_vcount, v_vtotal
  FROM public.verified_payments vp WHERE vp.donor_profile_id = ANY(v_ids) AND vp.status = 'ACTIVE';
  IF v_vcount > 0 AND p_override IS NOT TRUE THEN
    RAISE EXCEPTION 'This login has verified payments. Release it only with the explicit override.'
      USING HINT = 'needs_override';
  END IF;

  -- shares that come back to the pool: active profiles with an active commitment
  SELECT COALESCE(sum(c.shares_count), 0)::int INTO v_freed
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE dp.id = ANY(v_ids) AND dp.is_active = true AND c.status = 'ACTIVE';

  -- commitments end now (cycle snapshots are insert-only and stay as they are)
  UPDATE public.commitments c
  SET status = 'ENDED', end_cycle_id = v_cycle, deactivated_at = now(), next_shares_count = NULL
  WHERE c.donor_profile_id = ANY(v_ids) AND c.status = 'ACTIVE';

  -- profiles: deactivated effective now, detached from the login
  UPDATE public.donor_profiles dp
  SET is_active = false,
      deactivated_from_cycle = CASE WHEN dp.is_active THEN v_cycle ELSE COALESCE(dp.deactivated_from_cycle, v_cycle) END,
      account_id = NULL,
      updated_at = now()
  WHERE dp.id = ANY(v_ids);

  SELECT u.phone INTO v_phone FROM auth.users u WHERE u.id = v_account;
  v_masked := CASE WHEN v_phone IS NULL THEN NULL
                   ELSE '+' || repeat('*', GREATEST(length(v_phone) - 4, 0)) || right(v_phone, 4) END;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (p_actor, 'ADMIN_RELEASE_LOGIN', 'ACCOUNT', v_account::text,
          jsonb_build_object(
            'profile_ids', to_jsonb(v_ids),
            'profile_count', COALESCE(array_length(v_ids, 1), 0),
            'freed_shares', v_freed,
            'verified_count', v_vcount,
            'verified_total', v_vtotal,
            'override', COALESCE(p_override, false),
            'phone_masked', v_masked,
            'cycle', v_cycle));

  RETURN jsonb_build_object('success', true, 'status', 'RELEASED', 'account_id', v_account,
                            'released_profiles', COALESCE(array_length(v_ids, 1), 0), 'freed_shares', v_freed,
                            'verified_count', v_vcount, 'override', COALESCE(p_override, false));
END;
$$;

REVOKE ALL ON FUNCTION public.release_login_core(uuid, boolean, uuid) FROM PUBLIC, anon, authenticated;
