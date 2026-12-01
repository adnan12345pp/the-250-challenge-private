-- get_my_current_status: a 15th key, earlier_pending_cycle.
--
-- After the month rolls, a claim still PENDING from an earlier month leaves the donor's current-month status (the
-- function only looks at the current cycle), so the donor saw nothing about it. earlier_pending_cycle is the OLDEST
-- earlier cycle (YYYY-MM) in which THIS profile still has a PENDING claim, or null. VERIFIED, REJECTED and REVERSED
-- claims are not PENDING, so they drop out by themselves, and a claim verified or rejected later turns the key null.
--
-- Scope: only the profile asked for, which the function has already proven belongs to auth.uid() (same check as
-- before), so no other login's claim can show up here. The current month's own claim is never "earlier".
-- The body is identical to 20261122000002 except for the new variable, the query and the new key.
-- Same signature, same jsonb return type, same grants (authenticated only): no new function, table or privilege, so
-- the grants guard (test 16) and the read-only check need no change.
--
-- The client reads the key tolerantly (missing = no notice), so a frontend deployed before this migration works.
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
  v_claim_id uuid;
  v_claim_status text;
  v_claim_reason text;
  v_status text;
  v_next_shares int;
  v_reason text;
  v_reason_kind text;
  v_earlier text;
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

  SELECT pc.id, pc.status, pc.rejection_reason INTO v_claim_id, v_claim_status, v_claim_reason
  FROM public.payment_claims pc
  WHERE pc.donor_profile_id = p_profile_id AND pc.cycle_id = v_cycle
  ORDER BY (pc.status IN ('PENDING', 'VERIFIED')) DESC, pc.created_at DESC
  LIMIT 1;

  v_status := CASE v_claim_status
    WHEN 'PENDING' THEN 'PENDING'
    WHEN 'VERIFIED' THEN 'VERIFIED'
    WHEN 'REJECTED' THEN 'REJECTED'
    ELSE 'NOT_PAID'
  END;

  -- A reason is shown only while it still applies: the latest record is a rejection, or a reversal.
  IF v_claim_status = 'REJECTED' THEN
    v_reason := v_claim_reason;
    v_reason_kind := 'REJECTED';
  ELSIF v_claim_status = 'REVERSED' THEN
    SELECT pr.reason INTO v_reason
    FROM public.verified_payments vp
    JOIN public.payment_reversals pr ON pr.verified_payment_id = vp.id
    WHERE vp.claim_id = v_claim_id;
    v_reason_kind := 'REVERSED';
  END IF;
  IF v_reason IS NULL THEN
    v_reason_kind := NULL;
  END IF;

  -- The oldest earlier month in which this profile's claim is still waiting for the Trust office (YYYY-MM sorts as text).
  SELECT min(pc.cycle_id) INTO v_earlier
  FROM public.payment_claims pc
  WHERE pc.donor_profile_id = p_profile_id
    AND pc.status = 'PENDING'
    AND pc.cycle_id < v_cycle;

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
    'payment_ref', v_profile.payment_ref,
    'status_reason', v_reason,
    'status_reason_kind', v_reason_kind,
    'earlier_pending_cycle', v_earlier
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_current_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;
