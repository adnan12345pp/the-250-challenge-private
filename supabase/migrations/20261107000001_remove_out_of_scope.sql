-- Remove waitlist, guest donations, profile linking, reference registry.
-- Rewrites payment RPCs that depended on the registry.

-- 1. Drop obsolete functions
DROP FUNCTION IF EXISTS public.submit_guest_donation(text, text, text, numeric, text, text, text, text);
DROP FUNCTION IF EXISTS public.verify_guest_donation(uuid, text);
DROP FUNCTION IF EXISTS public.reject_guest_donation(uuid, text);
DROP FUNCTION IF EXISTS public.accept_waitlist_offer(uuid);
DROP FUNCTION IF EXISTS public.process_expired_waitlist_offers();
DROP FUNCTION IF EXISTS public.request_profile_link(uuid);
DROP FUNCTION IF EXISTS public.approve_profile_link(uuid);
DROP FUNCTION IF EXISTS public.normalize_payment_reference(text);

-- 2. Drop obsolete tables (policies go with them)
DROP TABLE IF EXISTS public.guest_donations;
DROP TABLE IF EXISTS public.guest_donation_rate_limits;
DROP TABLE IF EXISTS public.waitlist;
DROP TABLE IF EXISTS public.profile_link_requests;
DROP TABLE IF EXISTS public.transaction_reference_registry;

ALTER TABLE public.campaign_admin_settings
  DROP COLUMN IF EXISTS waitlist_offer_expiry_hours;

-- 3. Optional transaction reference, unique when supplied.
-- REJECTED claims are excluded, so the reference can be reused after rejection.
ALTER TABLE public.payment_claims ALTER COLUMN reference_no DROP NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_payment_claims_unique_reference
  ON public.payment_claims (upper(regexp_replace(trim(reference_no), '\s+', '', 'g')))
  WHERE reference_no IS NOT NULL AND status IN ('PENDING', 'VERIFIED', 'REVERSED');

-- 4. submit_payment_claim (no registry, reference optional)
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

  SELECT commitment_id, committed_shares, expected_amount
  INTO v_commitment_id, v_shares, v_amount
  FROM public.cycle_commitments
  WHERE cycle_id = p_cycle_id AND donor_profile_id = p_donor_profile_id
  FOR UPDATE;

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

-- 5. reject_payment_claim (registry update removed)
CREATE OR REPLACE FUNCTION public.reject_payment_claim(p_claim_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_claim public.payment_claims%ROWTYPE;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_claim_id IS NULL THEN
    RAISE EXCEPTION 'Claim ID is required.';
  END IF;
  IF p_reason IS NULL OR char_length(trim(p_reason)) < 5 THEN
    RAISE EXCEPTION 'Rejection reason is required and must be at least 5 characters.';
  END IF;
  IF char_length(trim(p_reason)) > 1000 THEN
    RAISE EXCEPTION 'Rejection reason exceeds maximum permitted length (1000 characters).';
  END IF;

  SELECT * INTO v_claim FROM public.payment_claims WHERE id = p_claim_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment claim not found.'; END IF;
  IF v_claim.status != 'PENDING' THEN
    RAISE EXCEPTION 'Claim cannot be rejected because status is %.', v_claim.status;
  END IF;

  UPDATE public.payment_claims
  SET status = 'REJECTED',
      notes = COALESCE(notes || E'\nRejection: ' || trim(p_reason), trim(p_reason)),
      updated_at = now()
  WHERE id = p_claim_id;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'REJECT_PAYMENT_CLAIM', 'PAYMENT_CLAIM', p_claim_id::text,
          jsonb_build_object('reason', trim(p_reason), 'actor_role', COALESCE(auth.role(), 'service_role')));

  RETURN jsonb_build_object('success', true, 'claim_id', p_claim_id);
END;
$$;

-- 6. reverse_verified_payment (registry update removed)
CREATE OR REPLACE FUNCTION public.reverse_verified_payment(p_verified_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_vp public.verified_payments%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_verified_payment_id IS NULL THEN
    RAISE EXCEPTION 'Verified payment ID is required.';
  END IF;
  IF p_reason IS NULL OR char_length(trim(p_reason)) < 5 THEN
    RAISE EXCEPTION 'Reversal reason is required and must be at least 5 characters.';
  END IF;
  IF char_length(trim(p_reason)) > 1000 THEN
    RAISE EXCEPTION 'Reversal reason exceeds maximum permitted length (1000 characters).';
  END IF;

  SELECT * INTO v_vp FROM public.verified_payments WHERE id = p_verified_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Verified payment not found.'; END IF;
  IF v_vp.status = 'REVERSED' THEN
    RAISE EXCEPTION 'This payment has already been reversed.';
  END IF;

  UPDATE public.verified_payments SET status = 'REVERSED' WHERE id = p_verified_payment_id;
  UPDATE public.payment_claims SET status = 'REVERSED', updated_at = now() WHERE id = v_vp.claim_id;

  INSERT INTO public.payment_reversals (verified_payment_id, reversed_by, reason, reversed_at)
  VALUES (p_verified_payment_id, auth.uid(), trim(p_reason), now())
  RETURNING id INTO v_reversal_id;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'REVERSE_VERIFIED_PAYMENT', 'VERIFIED_PAYMENT', p_verified_payment_id::text,
          jsonb_build_object('reversal_id', v_reversal_id, 'reason', trim(p_reason),
                             'actor_role', COALESCE(auth.role(), 'service_role')));

  RETURN jsonb_build_object('success', true, 'reversal_id', v_reversal_id);
END;
$$;