-- submit_payment_claim accepts UPI only.
--
-- Identical to the definition in 20261120000002 except the payment method check: BANK_TRANSFER (and anything else
-- that is not UPI) is refused with a friendly message. The app already sends 'UPI' always (the bank transfer option
-- is out of scope). The payment_claims.payment_method CHECK constraint is left alone on purpose, so old rows stay valid.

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
  IF p_payment_method = 'BANK_TRANSFER' THEN
    RAISE EXCEPTION 'Only UPI payments are accepted. Please pay by UPI and try again.';
  END IF;
  IF p_payment_method IS NULL OR p_payment_method <> 'UPI' THEN
    RAISE EXCEPTION 'Payment method is required and must be UPI.';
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
