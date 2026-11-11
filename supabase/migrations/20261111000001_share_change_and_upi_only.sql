-- Share changes (current-month adjustments + next-month queue), effective-amount plumbing,
-- next-month capacity guard, UPI-only payment instructions.
-- cycle_commitments snapshots stay immutable; adjustments are a separate append-only table.

-- ==============================================================================
-- 1. commitments.next_shares_count
-- ==============================================================================
ALTER TABLE public.commitments
  ADD COLUMN IF NOT EXISTS next_shares_count int NULL
  CHECK (next_shares_count IS NULL OR (next_shares_count >= 1 AND next_shares_count <= 4000));

-- ==============================================================================
-- 2. cycle_share_adjustments (append-only)
--    created_at uses clock_timestamp() so several adjustments in one transaction still order.
--    created_by has no FK on purpose (immutable table must not block auth-user deletion).
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.cycle_share_adjustments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  cycle_id text NOT NULL REFERENCES public.campaign_cycles(id) ON DELETE RESTRICT,
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE RESTRICT,
  previous_shares int NOT NULL CHECK (previous_shares >= 1 AND previous_shares <= 4000),
  new_shares int NOT NULL CHECK (new_shares >= 1 AND new_shares <= 4000),
  adjusted_amount numeric(12,2) NOT NULL CHECK (adjusted_amount = (new_shares * 250.00)),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  created_by uuid NULL
);

CREATE INDEX IF NOT EXISTS idx_cycle_share_adjustments_lookup
  ON public.cycle_share_adjustments(cycle_id, donor_profile_id, created_at DESC);

DROP TRIGGER IF EXISTS trg_immutable_cycle_share_adjustments ON public.cycle_share_adjustments;
CREATE TRIGGER trg_immutable_cycle_share_adjustments
  BEFORE UPDATE OR DELETE ON public.cycle_share_adjustments
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_table_immutability();

ALTER TABLE public.cycle_share_adjustments ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin views share adjustments"
  ON public.cycle_share_adjustments
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

REVOKE ALL ON TABLE public.cycle_share_adjustments FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.cycle_share_adjustments FROM authenticated;

-- ==============================================================================
-- 3. Internal helpers (no client access)
-- ==============================================================================
-- Effective shares/amount for a profile in a cycle: latest adjustment, else the snapshot.
CREATE OR REPLACE FUNCTION public.cycle_effective_commitment(p_cycle_id text, p_profile_id uuid)
RETURNS TABLE (eff_shares int, eff_amount numeric(12,2))
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(adj.new_shares, cc.committed_shares),
         COALESCE(adj.adjusted_amount, cc.expected_amount)
  FROM public.cycle_commitments cc
  LEFT JOIN LATERAL (
    SELECT a.new_shares, a.adjusted_amount
    FROM public.cycle_share_adjustments a
    WHERE a.cycle_id = cc.cycle_id AND a.donor_profile_id = cc.donor_profile_id
    ORDER BY a.created_at DESC, a.id DESC
    LIMIT 1
  ) adj ON true
  WHERE cc.cycle_id = p_cycle_id AND cc.donor_profile_id = p_profile_id;
$$;

-- Shares that will be committed next month by active profiles (queued change, else current).
CREATE OR REPLACE FUNCTION public.next_allocated_shares()
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(sum(COALESCE(c.next_shares_count, c.shares_count)), 0)::int
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE c.status = 'ACTIVE' AND dp.is_active = true;
$$;

REVOKE ALL ON FUNCTION public.cycle_effective_commitment(text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.next_allocated_shares() FROM PUBLIC, anon, authenticated;

-- ==============================================================================
-- 4. request_share_change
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
  v_others_next int;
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
      v_remaining := 4000 - public.allocated_shares();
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
    SELECT COALESCE(sum(COALESCE(c.next_shares_count, c.shares_count)), 0)::int INTO v_others_next
    FROM public.commitments c
    JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
    WHERE c.status = 'ACTIVE' AND dp.is_active = true AND c.donor_profile_id <> p_profile_id;

    v_own_next := COALESCE(v_comm.next_shares_count, v_comm.shares_count);

    IF v_others_next + p_new_shares > 4000 THEN
      v_remaining := GREATEST(4000 - (v_others_next + v_own_next), 0);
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
-- 5. initialize_cycle_commitments: apply queued share changes before snapshots
-- ==============================================================================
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
  v_applied int;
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

  -- Apply queued share changes (active profiles only), then snapshot
  UPDATE public.commitments c
  SET shares_count = c.next_shares_count, next_shares_count = NULL
  FROM public.donor_profiles dp
  WHERE dp.id = c.donor_profile_id
    AND dp.is_active = true
    AND c.status = 'ACTIVE'
    AND c.next_shares_count IS NOT NULL;
  GET DIAGNOSTICS v_applied = ROW_COUNT;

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
          jsonb_build_object('snapshots', v_count, 'total_shares', v_total, 'share_changes_applied', v_applied));

  RETURN jsonb_build_object('success', true, 'cycle_id', p_cycle_id, 'snapshots_created', v_count, 'total_shares', v_total);
END;
$$;

REVOKE ALL ON FUNCTION public.initialize_cycle_commitments(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.initialize_cycle_commitments(text) TO authenticated, service_role;

-- ==============================================================================
-- 6. get_payment_instructions: UPI only (bank columns stay in the table)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.get_payment_instructions();

CREATE FUNCTION public.get_payment_instructions()
RETURNS TABLE (upi_id text, upi_qr_url text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
STABLE
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required to view payment instructions.';
  END IF;

  RETURN QUERY
  SELECT p.upi_id, p.upi_qr_url
  FROM public.payment_instructions p
  WHERE p.key = 'main_campaign';
END;
$$;

REVOKE ALL ON FUNCTION public.get_payment_instructions() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_payment_instructions() TO authenticated;

-- ==============================================================================
-- 7. Effective amount everywhere the snapshot was read
-- ==============================================================================

-- 7a. get_my_current_status (+ next_shares)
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
  v_next_shares int;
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

  SELECT e.eff_shares, e.eff_amount INTO v_shares, v_amount
  FROM public.cycle_effective_commitment(v_cycle, p_profile_id) e;
  v_has_snapshot := FOUND;

  IF NOT v_has_snapshot THEN
    SELECT shares_count, (shares_count * 250.00)::numeric(12,2) INTO v_shares, v_amount
    FROM public.commitments
    WHERE donor_profile_id = p_profile_id AND status = 'ACTIVE';
  END IF;

  SELECT c.next_shares_count INTO v_next_shares
  FROM public.commitments c
  WHERE c.donor_profile_id = p_profile_id AND c.status = 'ACTIVE';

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
    'next_shares', v_next_shares,
    'expected_amount', v_amount,
    'payment_status', v_status,
    'can_pay', (v_profile.is_active AND v_has_snapshot AND v_status IN ('NOT_PAID', 'REJECTED'))
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_current_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;

-- 7b. submit_payment_claim (claim amount = effective amount)
CREATE OR REPLACE FUNCTION public.submit_payment_claim(
  p_donor_profile_id uuid,
  p_cycle_id text,
  p_payment_method text,
  p_reference_no text DEFAULT NULL,
  p_receipt_url text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_commitment_id uuid;
  v_shares int;
  v_amount numeric(12,2);
  v_claim_id uuid;
  v_ref text;
BEGIN
  IF p_donor_profile_id IS NULL THEN
    RAISE EXCEPTION 'Donor profile ID is required.';
  END IF;
  IF p_cycle_id IS NULL OR trim(p_cycle_id) = '' THEN
    RAISE EXCEPTION 'Cycle ID is required.';
  END IF;
  IF p_payment_method IS NULL OR p_payment_method NOT IN ('UPI', 'BANK_TRANSFER') THEN
    RAISE EXCEPTION 'Payment method is required and must be UPI or BANK_TRANSFER.';
  END IF;

  PERFORM 1 FROM public.donor_profiles
  WHERE id = p_donor_profile_id AND account_id = auth.uid() AND is_active = true
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Unauthorized: Invalid, inactive, or unowned donor profile.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = p_cycle_id AND is_active = true AND initialization_status = 'INITIALIZED'
  ) THEN
    RAISE EXCEPTION 'Cycle % is not active or initialized for payments.', p_cycle_id;
  END IF;

  SELECT cc.commitment_id, e.eff_shares, e.eff_amount
  INTO v_commitment_id, v_shares, v_amount
  FROM public.cycle_commitments cc
  CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
  WHERE cc.cycle_id = p_cycle_id AND cc.donor_profile_id = p_donor_profile_id
  FOR UPDATE OF cc;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No commitment snapshot found for this profile in cycle %.', p_cycle_id;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.payment_claims
    WHERE donor_profile_id = p_donor_profile_id
      AND cycle_id = p_cycle_id
      AND status IN ('PENDING', 'VERIFIED')
  ) THEN
    RAISE EXCEPTION 'A pending or verified payment claim already exists for this cycle.';
  END IF;

  v_ref := NULLIF(trim(COALESCE(p_reference_no, '')), '');
  IF v_ref IS NOT NULL THEN
    IF char_length(v_ref) < 4 THEN
      RAISE EXCEPTION 'Transaction reference number must be at least 4 characters.';
    END IF;
    IF char_length(v_ref) > 100 THEN
      RAISE EXCEPTION 'Transaction reference number exceeds 100 characters.';
    END IF;
  END IF;

  v_claim_id := gen_random_uuid();

  BEGIN
    INSERT INTO public.payment_claims (
      id, donor_profile_id, cycle_id, commitment_id,
      claimed_amount, shares_covered, payment_method,
      reference_no, receipt_url, notes, status
    ) VALUES (
      v_claim_id, p_donor_profile_id, p_cycle_id, v_commitment_id,
      v_amount, v_shares, p_payment_method,
      v_ref, p_receipt_url, p_notes, 'PENDING'
    );
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'This transaction reference has already been used or a claim already exists for this cycle.';
  END;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'SUBMIT_PAYMENT_CLAIM', 'PAYMENT_CLAIM', v_claim_id::text,
          jsonb_build_object('cycle_id', p_cycle_id, 'amount', v_amount));

  RETURN jsonb_build_object('success', true, 'claim_id', v_claim_id, 'amount', v_amount, 'shares', v_shares);
END;
$$;

REVOKE ALL ON FUNCTION public.submit_payment_claim(uuid, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_payment_claim(uuid, text, text, text, text, text) TO authenticated;

-- 7c. get_public_campaign_stats (shares_taken from effective shares)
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
    'shares_remaining', v_info.max_shares - v_taken,
    'total_participants', v_participants
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_campaign_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_campaign_stats() TO anon, authenticated;

-- 7d. admin_dashboard_summary (shares_paid_this_cycle from effective shares)
CREATE OR REPLACE FUNCTION public.admin_dashboard_summary()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := public.current_cycle_id();
  v_pledged int;
  v_income numeric(12,2);
  v_paid int;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  v_pledged := public.allocated_shares();

  SELECT COALESCE(sum(vp.verified_amount), 0)::numeric(12,2) INTO v_income
  FROM public.verified_payments vp
  WHERE vp.status = 'ACTIVE' AND vp.cycle_id = v_cycle;

  SELECT COALESCE(sum(e.eff_shares), 0)::int INTO v_paid
  FROM public.cycle_commitments cc
  CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
  WHERE cc.cycle_id = v_cycle
    AND EXISTS (
      SELECT 1 FROM public.payment_claims pc
      WHERE pc.donor_profile_id = cc.donor_profile_id
        AND pc.cycle_id = cc.cycle_id
        AND pc.status = 'VERIFIED'
    );

  RETURN jsonb_build_object(
    'pledged_shares', v_pledged,
    'realized_income', v_income,
    'shares_paid_this_cycle', v_paid
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_dashboard_summary() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_dashboard_summary() TO authenticated, service_role;

-- 7e. admin_list_payments (shares / expected_amount from effective values)
CREATE OR REPLACE FUNCTION public.admin_list_payments(
  p_cycle_id text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_limit int DEFAULT 50,
  p_offset int DEFAULT 0
)
RETURNS TABLE (
  profile_id uuid,
  full_name text,
  care_of text,
  shares int,
  expected_amount numeric(12,2),
  payment_status text,
  latest_claim_id uuid,
  reference_no text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := COALESCE(NULLIF(trim(COALESCE(p_cycle_id, '')), ''), public.current_cycle_id());
  v_search text := NULLIF(lower(trim(COALESCE(p_search, ''))), '');
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF v_cycle !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('NOT_PAID', 'PENDING', 'VERIFIED', 'REJECTED') THEN
    RAISE EXCEPTION 'Invalid status filter. Expected NOT_PAID, PENDING, VERIFIED or REJECTED.';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 200 THEN
    RAISE EXCEPTION 'Limit must be between 1 and 200.';
  END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'Offset must be 0 or greater.';
  END IF;

  RETURN QUERY
  SELECT q.pid, q.pname, q.pcare, q.pshares, q.pamount, q.pstatus, q.claim_id, q.claim_ref
  FROM (
    SELECT
      dp.id AS pid,
      dp.full_name AS pname,
      dp.care_of AS pcare,
      e.eff_shares AS pshares,
      e.eff_amount AS pamount,
      (CASE lc.status
         WHEN 'PENDING' THEN 'PENDING'
         WHEN 'VERIFIED' THEN 'VERIFIED'
         WHEN 'REJECTED' THEN 'REJECTED'
         ELSE 'NOT_PAID'
       END)::text AS pstatus,
      lc.id AS claim_id,
      lc.reference_no AS claim_ref
    FROM public.cycle_commitments cc
    JOIN public.donor_profiles dp ON dp.id = cc.donor_profile_id
    CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
    LEFT JOIN LATERAL (
      SELECT pc.id, pc.status, pc.reference_no
      FROM public.payment_claims pc
      WHERE pc.donor_profile_id = cc.donor_profile_id
        AND pc.cycle_id = cc.cycle_id
      ORDER BY (pc.status IN ('PENDING', 'VERIFIED')) DESC, pc.created_at DESC, pc.id DESC
      LIMIT 1
    ) lc ON true
    WHERE cc.cycle_id = v_cycle
      AND (v_search IS NULL
           OR position(v_search IN lower(dp.full_name)) > 0
           OR position(v_search IN lower(COALESCE(dp.care_of, ''))) > 0)
  ) q
  WHERE p_status IS NULL OR q.pstatus = p_status
  ORDER BY q.pname, q.pid
  LIMIT p_limit OFFSET p_offset;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_payments(text, text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_payments(text, text, text, int, int) TO authenticated, service_role;

-- 7f. admin_send_reminders (amount in the text = effective amount; rules unchanged)
CREATE OR REPLACE FUNCTION public.admin_send_reminders(
  p_cycle_id text,
  p_profile_ids uuid[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_account uuid;
  v_active boolean;
  v_deact_from text;
  v_amount numeric(12,2);
  v_claim_status text;
  v_reason text;
  v_label text;
  v_requested int := 0;
  v_reminded int := 0;
  v_skipped jsonb := '[]'::jsonb;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_cycle_id IS NULL OR p_cycle_id !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.campaign_cycles WHERE id = p_cycle_id) THEN
    RAISE EXCEPTION 'Cycle % does not exist.', p_cycle_id;
  END IF;
  IF p_profile_ids IS NULL THEN
    RAISE EXCEPTION 'Profile IDs are required.';
  END IF;

  v_label := trim(to_char(to_date(p_cycle_id || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));

  FOR v_id IN
    SELECT DISTINCT x FROM unnest(p_profile_ids) AS x WHERE x IS NOT NULL ORDER BY x
  LOOP
    v_requested := v_requested + 1;
    v_reason := NULL;

    SELECT dp.account_id, dp.is_active, dp.deactivated_from_cycle
    INTO v_account, v_active, v_deact_from
    FROM public.donor_profiles dp WHERE dp.id = v_id;
    IF NOT FOUND THEN
      v_reason := 'NOT_FOUND';
    ELSE
      SELECT e.eff_amount INTO v_amount
      FROM public.cycle_effective_commitment(p_cycle_id, v_id) e;

      IF NOT FOUND THEN
        v_reason := 'NO_SNAPSHOT';
      ELSIF v_account IS NULL THEN
        v_reason := 'NO_ACCOUNT';
      ELSE
        SELECT pc.status INTO v_claim_status
        FROM public.payment_claims pc
        WHERE pc.donor_profile_id = v_id AND pc.cycle_id = p_cycle_id
        ORDER BY (pc.status IN ('PENDING', 'VERIFIED')) DESC, pc.created_at DESC, pc.id DESC
        LIMIT 1;

        IF v_claim_status = 'PENDING' THEN
          v_reason := 'CLAIM_PENDING';
        ELSIF v_claim_status = 'VERIFIED' THEN
          v_reason := 'CLAIM_VERIFIED';
        ELSIF v_active = false OR (v_deact_from IS NOT NULL AND v_deact_from <= p_cycle_id) THEN
          v_reason := 'DEACTIVATED';
        END IF;
      END IF;
    END IF;

    IF v_reason IS NOT NULL THEN
      v_skipped := v_skipped || jsonb_build_object('profile_id', v_id, 'reason', v_reason);
    ELSE
      INSERT INTO public.notifications (account_id, donor_profile_id, kind, title, body)
      VALUES (v_account, v_id, 'REMINDER', 'Payment reminder',
              format('Your contribution of ₹%s for %s is due. Please pay and submit your payment claim.', v_amount, v_label));

      INSERT INTO public.reminder_logs (donor_profile_id, cycle_id, reminder_type, channel, delivery_status)
      VALUES (v_id, p_cycle_id, 'ADMIN_MANUAL', 'WEB_PUSH', 'ACCEPTED_BY_SERVICE');

      v_reminded := v_reminded + 1;
    END IF;
  END LOOP;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'ADMIN_SEND_REMINDERS', 'CAMPAIGN_CYCLE', p_cycle_id,
          jsonb_build_object('requested', v_requested, 'reminded', v_reminded,
                             'skipped', jsonb_array_length(v_skipped),
                             'actor_role', COALESCE(auth.role(), 'service_role')));

  RETURN jsonb_build_object(
    'requested', v_requested,
    'reminded', v_reminded,
    'skipped', jsonb_array_length(v_skipped),
    'skipped_details', v_skipped
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_send_reminders(text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_send_reminders(text, uuid[]) TO authenticated, service_role;

-- ==============================================================================
-- 8. Next-month capacity guard on register / reactivate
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
  v_allocated int;
  v_next_allocated int;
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
  v_next_allocated int;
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

  v_allocated := public.allocated_shares();
  IF v_allocated + v_comm.shares_count > 4000 THEN
    RAISE EXCEPTION 'Not enough shares available to reactivate. Needed: %, remaining: %.',
                    v_comm.shares_count, (4000 - v_allocated);
  END IF;

  v_next_allocated := public.next_allocated_shares();
  IF v_next_allocated + COALESCE(v_comm.next_shares_count, v_comm.shares_count) > 4000 THEN
    RAISE EXCEPTION 'Not enough shares available for next month. Remaining: %.', GREATEST(4000 - v_next_allocated, 0);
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
