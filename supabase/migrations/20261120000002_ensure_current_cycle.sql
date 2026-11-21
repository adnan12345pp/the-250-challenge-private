-- Cycle initialization that does not depend on a person pressing a button.
--
--  * _initialize_cycle_core(): the body of initialize_cycle_commitments, unchanged except for an audit
--    'source' key and no authorization check. Internal: no client can call it.
--  * initialize_cycle_commitments(): same signature, same guard (admin or service_role), now calls the core.
--  * ensure_current_cycle(): idempotent, race-free. Computes the month in Asia/Kolkata, returns
--    already_initialized without taking the lock when the cycle exists, otherwise runs the core under
--    lock_campaign(). Meant for pg_cron (see supabase/ops/schedule-cycle-cron.sql) and service_role.
--  * claim_cycle_id() / claim_cycle_is_open(): the ONE place that decides which cycle a user pays for and
--    whether claims are accepted for it. Business rule 3 (can users still claim last month after the month
--    rolls?) lives here: change these two functions, nothing else. Behaviour today is unchanged.

CREATE OR REPLACE FUNCTION public._initialize_cycle_core(p_cycle_id text, p_source text DEFAULT 'admin')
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
          jsonb_build_object('snapshots', v_count, 'total_shares', v_total, 'share_changes_applied', v_applied,
                             'source', p_source));

  RETURN jsonb_build_object('success', true, 'cycle_id', p_cycle_id, 'snapshots_created', v_count, 'total_shares', v_total);
END;
$$;

REVOKE ALL ON FUNCTION public._initialize_cycle_core(text, text) FROM PUBLIC, anon, authenticated;


-- initialize_cycle_commitments: same contract as before (admin or service_role, current cycle only).
CREATE OR REPLACE FUNCTION public.initialize_cycle_commitments(p_cycle_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  RETURN public._initialize_cycle_core(p_cycle_id, 'admin');
END;
$$;

REVOKE ALL ON FUNCTION public.initialize_cycle_commitments(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.initialize_cycle_commitments(text) TO authenticated, service_role;

-- ensure_current_cycle: safe to call any number of times, from any number of sessions.
CREATE OR REPLACE FUNCTION public.ensure_current_cycle()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := public.current_cycle_id();  -- Asia/Kolkata month
BEGIN
  -- Fast path, no lock: the normal case on every tick after the first one of the month.
  IF EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = v_cycle AND initialization_status = 'INITIALIZED'
  ) THEN
    RETURN jsonb_build_object('success', true, 'cycle_id', v_cycle, 'already_initialized', true);
  END IF;

  -- Slow path: the core takes lock_campaign() and re-checks under FOR UPDATE, so two concurrent callers
  -- cannot both initialize; the second one returns already_initialized.
  RETURN public._initialize_cycle_core(v_cycle, 'ensure_current_cycle');
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_current_cycle() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ensure_current_cycle() TO service_role;

-- The ONE place for the claim-cycle rule (business rule 3).
-- Which cycle a user is paying for right now:
CREATE OR REPLACE FUNCTION public.claim_cycle_id()
RETURNS text
LANGUAGE sql
STABLE
AS $$
  SELECT public.current_cycle_id();
$$;

-- Are claims accepted for this cycle? Today: the cycle is the active, initialized one.
CREATE OR REPLACE FUNCTION public.claim_cycle_is_open(p_cycle_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = p_cycle_id AND is_active = true AND initialization_status = 'INITIALIZED'
  );
$$;

REVOKE ALL ON FUNCTION public.claim_cycle_id() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_cycle_is_open(text) FROM PUBLIC, anon, authenticated;

-- get_my_current_status: identical to 20261120000001 except it asks claim_cycle_id() for the cycle.
CREATE OR REPLACE FUNCTION public.get_my_current_status(p_profile_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_profile public.donor_profiles%ROWTYPE;
  v_cycle text := public.claim_cycle_id();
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
    'can_pay', (v_profile.is_active AND v_has_snapshot AND v_status IN ('NOT_PAID', 'REJECTED')),
    'payment_ref', v_profile.payment_ref
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_current_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;

-- submit_payment_claim: identical to 20261111000001 except the cycle check goes through claim_cycle_is_open().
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

  IF NOT public.claim_cycle_is_open(p_cycle_id) THEN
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

