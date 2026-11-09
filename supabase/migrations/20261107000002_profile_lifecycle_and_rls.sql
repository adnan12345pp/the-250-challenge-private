-- Profile lifecycle, simplified cycle init, RLS lockdown.

-- 1. Columns
ALTER TABLE public.donor_profiles
  ADD COLUMN IF NOT EXISTS care_of text NULL,
  ADD COLUMN IF NOT EXISTS deactivated_from_cycle text NULL;

ALTER TABLE public.donor_profiles ALTER COLUMN phone_number DROP NOT NULL;

ALTER TABLE public.donor_profiles
  ADD CONSTRAINT chk_deactivated_from_cycle_fmt
  CHECK (deactivated_from_cycle IS NULL OR deactivated_from_cycle ~ '^[0-9]{4}-(0[1-9]|1[0-2])$');

-- 2. Remove old commitment RPCs (no share-change feature in spec)
DROP FUNCTION IF EXISTS public.alter_commitment_shares(uuid, int);
DROP FUNCTION IF EXISTS public.commit_shares(uuid, int);
DROP FUNCTION IF EXISTS public.deactivate_commitment(uuid);

-- 3. Helpers
CREATE OR REPLACE FUNCTION public.current_cycle_id()
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM');
$$;

CREATE OR REPLACE FUNCTION public.next_cycle_id()
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT to_char(date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata') + interval '1 month', 'YYYY-MM');
$$;

CREATE OR REPLACE FUNCTION public.lock_campaign()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Critical: Campaign settings lock row (key: main_campaign) is missing. Cannot acquire capacity lock.';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.allocated_shares()
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(sum(c.shares_count), 0)::int
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE c.status = 'ACTIVE' AND dp.is_active = true;
$$;

REVOKE ALL ON FUNCTION public.lock_campaign() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.allocated_shares() FROM PUBLIC, anon, authenticated;

-- 4. Register donor profile (signup first profile + "Add profile")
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

  v_allocated := public.allocated_shares();
  IF v_allocated + p_shares_count > 4000 THEN
    RAISE EXCEPTION 'Not enough shares available. Remaining: %.', (4000 - v_allocated);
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

-- 5. Deactivate profile
CREATE OR REPLACE FUNCTION public.deactivate_donor_profile(p_profile_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_profile public.donor_profiles%ROWTYPE;
  v_cycle text := public.current_cycle_id();
  v_next text := public.next_cycle_id();
  v_pending boolean;
  v_verified boolean;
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
  IF NOT v_profile.is_active THEN
    RAISE EXCEPTION 'This profile is already deactivated.';
  END IF;
  IF v_profile.deactivated_from_cycle IS NOT NULL THEN
    RAISE EXCEPTION 'Deactivation is already scheduled from %.', v_profile.deactivated_from_cycle;
  END IF;

  SELECT
    COALESCE(bool_or(status = 'PENDING'), false),
    COALESCE(bool_or(status = 'VERIFIED'), false)
  INTO v_pending, v_verified
  FROM public.payment_claims
  WHERE donor_profile_id = p_profile_id AND cycle_id = v_cycle;

  IF v_pending THEN
    RAISE EXCEPTION 'Deactivation blocked: a payment claim is awaiting admin verification.';
  END IF;

  IF v_verified THEN
    UPDATE public.donor_profiles
    SET deactivated_from_cycle = v_next, updated_at = now()
    WHERE id = p_profile_id;
  ELSE
    UPDATE public.donor_profiles
    SET is_active = false, deactivated_from_cycle = v_cycle, updated_at = now()
    WHERE id = p_profile_id;
  END IF;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'DEACTIVATE_DONOR_PROFILE', 'DONOR_PROFILE', p_profile_id::text,
          jsonb_build_object('effective_cycle', CASE WHEN v_verified THEN v_next ELSE v_cycle END));

  RETURN jsonb_build_object(
    'success', true,
    'status', CASE WHEN v_verified THEN 'SCHEDULED' ELSE 'DEACTIVATED' END,
    'effective_cycle', CASE WHEN v_verified THEN v_next ELSE v_cycle END
  );
END;
$$;

-- 6. Reactivate profile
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
  v_allocated int;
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

  -- Fully deactivated: capacity check, then reactivate from current month
  SELECT * INTO v_comm
  FROM public.commitments
  WHERE donor_profile_id = p_profile_id AND status = 'ACTIVE';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No commitment found for this profile.';
  END IF;

  v_allocated := public.allocated_shares();
  IF v_allocated + v_comm.shares_count > 4000 THEN
    RAISE EXCEPTION 'Not enough shares available to reactivate. Needed: %, remaining: %.',
                    v_comm.shares_count, (4000 - v_allocated);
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

-- 7. Current-month status for the user dashboard (replaces direct table reads)
CREATE OR REPLACE FUNCTION public.get_my_current_status(p_profile_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_profile public.donor_profiles%ROWTYPE;
  v_cycle text := public.current_cycle_id();
  v_shares int;
  v_amount numeric(12,2);
  v_has_snapshot boolean;
  v_claim_status text;
  v_status text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  SELECT * INTO v_profile
  FROM public.donor_profiles
  WHERE id = p_profile_id AND account_id = auth.uid();

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profile not found or unauthorized.';
  END IF;

  SELECT committed_shares, expected_amount INTO v_shares, v_amount
  FROM public.cycle_commitments
  WHERE cycle_id = v_cycle AND donor_profile_id = p_profile_id;
  v_has_snapshot := FOUND;

  IF NOT v_has_snapshot THEN
    SELECT shares_count, (shares_count * 250.00)::numeric(12,2) INTO v_shares, v_amount
    FROM public.commitments
    WHERE donor_profile_id = p_profile_id AND status = 'ACTIVE';
  END IF;

  SELECT status INTO v_claim_status
  FROM public.payment_claims
  WHERE donor_profile_id = p_profile_id AND cycle_id = v_cycle
  ORDER BY (status IN ('PENDING', 'VERIFIED')) DESC, created_at DESC
  LIMIT 1;

  v_status := CASE v_claim_status
    WHEN 'PENDING' THEN 'PENDING'
    WHEN 'VERIFIED' THEN 'VERIFIED'
    WHEN 'REJECTED' THEN 'REJECTED'
    ELSE 'NOT_PAID'
  END;

  RETURN jsonb_build_object(
    'profile_id', v_profile.id,
    'full_name', v_profile.full_name,
    'care_of', v_profile.care_of,
    'is_active', v_profile.is_active,
    'deactivated_from_cycle', v_profile.deactivated_from_cycle,
    'cycle_id', v_cycle,
    'shares', v_shares,
    'expected_amount', v_amount,
    'payment_status', v_status,
    'can_pay', (v_profile.is_active AND v_has_snapshot AND v_status IN ('NOT_PAID', 'REJECTED'))
  );
END;
$$;

-- 8. Initialize cycle (current month only, run on the 1st)
CREATE OR REPLACE FUNCTION public.initialize_cycle_commitments(p_cycle_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_current text := public.current_cycle_id();
  v_status text;
  v_total int;
  v_count int;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  IF p_cycle_id IS NULL OR p_cycle_id !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;

  IF p_cycle_id <> v_current THEN
    RAISE EXCEPTION 'Cannot initialize cycle %. Only the current cycle (%) can be initialized.', p_cycle_id, v_current;
  END IF;

  PERFORM public.lock_campaign();

  INSERT INTO public.campaign_cycles (
    id, cycle_label, start_date, end_date, due_date, initialization_status, is_active
  ) VALUES (
    p_cycle_id,
    trim(to_char(to_date(p_cycle_id || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY')),
    to_date(p_cycle_id || '-01', 'YYYY-MM-DD'),
    (to_date(p_cycle_id || '-01', 'YYYY-MM-DD') + interval '1 month - 1 day')::date,
    (to_date(p_cycle_id || '-01', 'YYYY-MM-DD') + interval '9 days')::date,
    'PENDING_INITIALIZATION',
    false
  ) ON CONFLICT (id) DO NOTHING;

  SELECT initialization_status INTO v_status
  FROM public.campaign_cycles WHERE id = p_cycle_id FOR UPDATE;

  IF v_status = 'INITIALIZED' THEN
    RETURN jsonb_build_object('success', true, 'cycle_id', p_cycle_id, 'already_initialized', true);
  END IF;

  -- Apply scheduled deactivations that take effect this cycle
  UPDATE public.donor_profiles
  SET is_active = false, updated_at = now()
  WHERE is_active = true
    AND deactivated_from_cycle IS NOT NULL
    AND deactivated_from_cycle <= p_cycle_id;

  -- Snapshots for active profiles (insert only)
  INSERT INTO public.cycle_commitments (cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount)
  SELECT p_cycle_id, c.donor_profile_id, c.id, c.shares_count, (c.shares_count * 250.00)::numeric(12,2)
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE dp.is_active = true AND c.status = 'ACTIVE'
  ON CONFLICT (cycle_id, donor_profile_id) DO NOTHING;

  SELECT COALESCE(sum(committed_shares), 0), count(*) INTO v_total, v_count
  FROM public.cycle_commitments WHERE cycle_id = p_cycle_id;

  IF v_total > 4000 THEN
    RAISE EXCEPTION 'Capacity violation: total shares % exceeds 4,000.', v_total;
  END IF;

  UPDATE public.campaign_cycles SET is_active = false WHERE id <> p_cycle_id AND is_active = true;
  UPDATE public.campaign_cycles
  SET initialization_status = 'INITIALIZED', is_active = true
  WHERE id = p_cycle_id;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'INITIALIZE_CYCLE', 'CAMPAIGN_CYCLE', p_cycle_id,
          jsonb_build_object('snapshots', v_count, 'total_shares', v_total));

  RETURN jsonb_build_object('success', true, 'cycle_id', p_cycle_id, 'snapshots_created', v_count, 'total_shares', v_total);
END;
$$;

-- 9. Grants
REVOKE ALL ON FUNCTION public.register_donor_profile(text, text, text, int, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_donor_profile(text, text, text, int, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.deactivate_donor_profile(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.deactivate_donor_profile(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.reactivate_donor_profile(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reactivate_donor_profile(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.get_my_current_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.initialize_cycle_commitments(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.initialize_cycle_commitments(text) TO authenticated, service_role;

-- 10. RLS lockdown: users get no payment history, no direct profile insert
DROP POLICY IF EXISTS "Authenticated users can create own donor profile" ON public.donor_profiles;
REVOKE INSERT ON TABLE public.donor_profiles FROM authenticated;

DROP POLICY IF EXISTS "Donors view own cycle snapshots or admin views all" ON public.cycle_commitments;
CREATE POLICY "Admin views cycle snapshots" ON public.cycle_commitments
  FOR SELECT TO authenticated USING (public.is_admin());

DROP POLICY IF EXISTS "Donors view own payment claims or admin views all" ON public.payment_claims;
CREATE POLICY "Admin views payment claims" ON public.payment_claims
  FOR SELECT TO authenticated USING (public.is_admin());

DROP POLICY IF EXISTS "Donors view own verified payments or admin views all" ON public.verified_payments;
CREATE POLICY "Admin views verified payments" ON public.verified_payments
  FOR SELECT TO authenticated USING (public.is_admin());

DROP POLICY IF EXISTS "Donors view own reminder logs or admin views all" ON public.reminder_logs;
CREATE POLICY "Admin views reminder logs" ON public.reminder_logs
  FOR SELECT TO authenticated USING (public.is_admin());