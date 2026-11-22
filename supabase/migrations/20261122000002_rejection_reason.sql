-- Rejection and reversal reasons for the donor, and a proper column for the rejection reason.
--
--  * payment_claims.rejection_reason: set by reject_payment_claim (bulk_reject_claims goes through it). Until now
--    the reason lived only in payment_claims.notes (alone when the claim had no notes, as "<notes>\nRejection:
--    <reason>" when it had), and in the donor's notification text. Existing REJECTED claims are backfilled from
--    the notes with _rejection_reason_from_notes() (the same rule the admin screen used as a parser).
--  * get_my_current_status: two new keys, status_reason and status_reason_kind. They are filled only when the
--    latest payment record of the claim cycle is REJECTED (its rejection_reason) or REVERSED (the reversal reason,
--    from payment_reversals). In every other state both are null, so a donor never sees a reason that no longer
--    applies. The payment_status values are unchanged (a reversed payment still reads NOT_PAID).
--  * The admin read RPCs of 20261122000001 return rejection_reason too (the admin card reads it first and falls
--    back to the notes parser). Their return types change, so they are dropped and recreated with the same grants.
--  * Donors still have no privilege on payment_claims: they see the reason only through get_my_current_status,
--    only for their own profile (the function already refuses other profiles).
-- Existing grants are kept (CREATE OR REPLACE); the new internal helper gets no client privilege.

ALTER TABLE public.payment_claims
  ADD COLUMN IF NOT EXISTS rejection_reason text;

ALTER TABLE public.payment_claims
  DROP CONSTRAINT IF EXISTS payment_claims_rejection_reason_length;
ALTER TABLE public.payment_claims
  ADD CONSTRAINT payment_claims_rejection_reason_length
  CHECK (rejection_reason IS NULL OR char_length(rejection_reason) BETWEEN 1 AND 1000);

-- The reason inside the claim notes of a REJECTED claim: after "Rejection:" when the notes have that line,
-- otherwise the whole notes (reject_payment_claim stored the reason alone when the claim had no notes).
-- Blank gives NULL; longer than 1000 characters is cut.
CREATE OR REPLACE FUNCTION public._rejection_reason_from_notes(p_notes text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
  SELECT NULLIF(
    left(
      btrim(
        COALESCE(
          substring(p_notes FROM '(?:^|\n)Rejection:\s*(.*)$'),
          p_notes
        )
      ),
      1000
    ),
    ''
  );
$$;

REVOKE ALL ON FUNCTION public._rejection_reason_from_notes(text) FROM PUBLIC, anon, authenticated;

-- Backfill (safe to run again: only rows without a reason are touched)
UPDATE public.payment_claims
SET rejection_reason = public._rejection_reason_from_notes(notes)
WHERE status = 'REJECTED' AND rejection_reason IS NULL;

-- ==============================================================================
-- reject_payment_claim: also stores the reason in its own column
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.reject_payment_claim(p_claim_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_claim public.payment_claims%ROWTYPE;
  v_account_id uuid;
  v_label text;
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
      rejection_reason = trim(p_reason),
      updated_at = now()
  WHERE id = p_claim_id;

  SELECT dp.account_id INTO v_account_id
  FROM public.donor_profiles dp WHERE dp.id = v_claim.donor_profile_id;

  IF v_account_id IS NOT NULL THEN
    v_label := trim(to_char(to_date(v_claim.cycle_id || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
    INSERT INTO public.notifications (account_id, donor_profile_id, kind, title, body)
    VALUES (v_account_id, v_claim.donor_profile_id, 'PAYMENT_REJECTED', 'Payment not verified',
            format('Your payment claim for %s was not verified. Reason: %s', v_label, trim(p_reason)));
  END IF;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'REJECT_PAYMENT_CLAIM', 'PAYMENT_CLAIM', p_claim_id::text,
          jsonb_build_object('reason', trim(p_reason), 'actor_role', COALESCE(auth.role(), 'service_role')));

  RETURN jsonb_build_object('success', true, 'claim_id', p_claim_id);
END;
$$;

REVOKE ALL ON FUNCTION public.reject_payment_claim(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_payment_claim(uuid, text) TO authenticated, service_role;

-- ==============================================================================
-- get_my_current_status: status_reason / status_reason_kind
-- ==============================================================================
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
    'status_reason_kind', v_reason_kind
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_current_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;

-- ==============================================================================
-- Admin read RPCs: rejection_reason added (return types change: drop and recreate)
-- ==============================================================================
DROP FUNCTION IF EXISTS public.admin_payment_queue(text, text, boolean, int, int);
DROP FUNCTION IF EXISTS public.admin_claim_history(uuid, text, text, text, int, int);
DROP FUNCTION IF EXISTS public._admin_cycle_rows(text);

CREATE OR REPLACE FUNCTION public._admin_cycle_rows(p_cycle text)
RETURNS TABLE (
  profile_id uuid,
  full_name text,
  care_of text,
  phone_number text,
  payment_ref text,
  shares int,
  expected_amount numeric(12,2),
  profile_status text,
  payment_status text,
  claim_id uuid,
  claimed_amount numeric(12,2),
  reference_no text,
  claim_created_at timestamptz,
  claim_notes text,
  rejection_reason text,
  verified_payment_id uuid,
  utr_other_claims int,
  counted boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  RETURN QUERY
  SELECT
    dp.id,
    dp.full_name,
    dp.care_of,
    dp.phone_number,
    dp.payment_ref,
    e.eff_shares,
    e.eff_amount,
    (CASE
       WHEN NOT dp.is_active THEN 'DEACTIVATED'
       WHEN dp.deactivated_from_cycle IS NOT NULL THEN 'DEACTIVATION_SCHEDULED'
       ELSE 'ACTIVE'
     END)::text,
    (CASE lc.status
       WHEN 'PENDING' THEN 'PENDING'
       WHEN 'VERIFIED' THEN 'VERIFIED'
       WHEN 'REJECTED' THEN 'REJECTED'
       WHEN 'REVERSED' THEN 'REVERSED'
       ELSE 'NOT_PAID'
     END)::text,
    lc.id,
    lc.claimed_amount,
    lc.reference_no,
    lc.created_at,
    lc.notes,
    lc.rejection_reason,
    vp.id,
    (CASE
       WHEN lc.reference_no IS NULL THEN 0
       ELSE (
         SELECT count(*)
         FROM public.payment_claims o
         WHERE o.id <> lc.id
           AND o.reference_no IS NOT NULL
           AND upper(regexp_replace(trim(o.reference_no), '\s+', '', 'g'))
               = upper(regexp_replace(trim(lc.reference_no), '\s+', '', 'g'))
       )
     END)::int,
    NOT (NOT dp.is_active AND COALESCE(lc.status, '') NOT IN ('PENDING', 'VERIFIED'))
  FROM public.cycle_commitments cc
  JOIN public.donor_profiles dp ON dp.id = cc.donor_profile_id
  CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
  LEFT JOIN LATERAL (
    SELECT pc.id, pc.status, pc.claimed_amount, pc.reference_no, pc.created_at, pc.notes, pc.rejection_reason
    FROM public.payment_claims pc
    WHERE pc.donor_profile_id = cc.donor_profile_id
      AND pc.cycle_id = cc.cycle_id
    ORDER BY (pc.status IN ('PENDING', 'VERIFIED')) DESC, pc.created_at DESC, pc.id DESC
    LIMIT 1
  ) lc ON true
  LEFT JOIN public.verified_payments vp ON vp.claim_id = lc.id AND vp.status = 'ACTIVE'
  WHERE cc.cycle_id = p_cycle;
END;
$$;

REVOKE ALL ON FUNCTION public._admin_cycle_rows(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_payment_queue(
  p_status text DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_include_inactive boolean DEFAULT false,
  p_limit int DEFAULT 25,
  p_offset int DEFAULT 0
)
RETURNS TABLE (
  profile_id uuid,
  full_name text,
  care_of text,
  phone_number text,
  payment_ref text,
  shares int,
  expected_amount numeric(12,2),
  profile_status text,
  payment_status text,
  claim_id uuid,
  claimed_amount numeric(12,2),
  reference_no text,
  claim_created_at timestamptz,
  claim_notes text,
  rejection_reason text,
  verified_payment_id uuid,
  utr_other_claims int,
  total_count int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := public.current_cycle_id();
  v_search text := NULLIF(lower(trim(COALESCE(p_search, ''))), '');
  v_all boolean := COALESCE(p_include_inactive, false);
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('PENDING', 'VERIFIED', 'REJECTED', 'UNPAID') THEN
    RAISE EXCEPTION 'Invalid status filter. Expected PENDING, VERIFIED, REJECTED or UNPAID.';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 200 THEN
    RAISE EXCEPTION 'Limit must be between 1 and 200.';
  END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'Offset must be 0 or greater.';
  END IF;

  RETURN QUERY
  SELECT
    r.profile_id, r.full_name, r.care_of, r.phone_number, r.payment_ref, r.shares, r.expected_amount,
    r.profile_status, r.payment_status, r.claim_id, r.claimed_amount, r.reference_no, r.claim_created_at,
    r.claim_notes, r.rejection_reason, r.verified_payment_id, r.utr_other_claims,
    (count(*) OVER ())::int
  FROM public._admin_cycle_rows(v_cycle) r
  WHERE (v_all OR r.counted)
    AND (p_status IS NULL
         OR (p_status = 'UNPAID' AND r.payment_status IN ('NOT_PAID', 'REVERSED'))
         OR (p_status <> 'UNPAID' AND r.payment_status = p_status))
    AND (v_search IS NULL
         OR position(v_search IN lower(r.full_name)) > 0
         OR position(v_search IN lower(COALESCE(r.care_of, ''))) > 0
         OR position(v_search IN lower(COALESCE(r.phone_number, ''))) > 0
         OR position(v_search IN lower(COALESCE(r.reference_no, ''))) > 0
         OR position(v_search IN lower(COALESCE(r.payment_ref, ''))) > 0)
  ORDER BY
    (r.payment_status = 'PENDING') DESC,
    CASE WHEN r.payment_status = 'PENDING' THEN r.claim_created_at END ASC,
    r.full_name, r.profile_id
  LIMIT p_limit OFFSET p_offset;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_payment_queue(text, text, boolean, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_payment_queue(text, text, boolean, int, int) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.admin_claim_history(
  p_profile_id uuid DEFAULT NULL,
  p_cycle_id text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_limit int DEFAULT 25,
  p_offset int DEFAULT 0
)
RETURNS TABLE (
  claim_id uuid,
  profile_id uuid,
  full_name text,
  care_of text,
  phone_number text,
  payment_ref text,
  cycle_id text,
  claimed_amount numeric(12,2),
  reference_no text,
  status text,
  claim_created_at timestamptz,
  notes text,
  rejection_reason text,
  verified_payment_id uuid,
  verified_at timestamptz,
  reversal_reason text,
  total_count int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := NULLIF(trim(COALESCE(p_cycle_id, '')), '');
  v_search text := NULLIF(lower(trim(COALESCE(p_search, ''))), '');
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF v_cycle IS NOT NULL AND v_cycle !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('PENDING', 'VERIFIED', 'REJECTED', 'REVERSED') THEN
    RAISE EXCEPTION 'Invalid status filter. Expected PENDING, VERIFIED, REJECTED or REVERSED.';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 200 THEN
    RAISE EXCEPTION 'Limit must be between 1 and 200.';
  END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'Offset must be 0 or greater.';
  END IF;

  RETURN QUERY
  SELECT
    pc.id,
    dp.id,
    dp.full_name,
    dp.care_of,
    dp.phone_number,
    dp.payment_ref,
    pc.cycle_id,
    pc.claimed_amount,
    pc.reference_no,
    pc.status,
    pc.created_at,
    pc.notes,
    pc.rejection_reason,
    (CASE WHEN vp.status = 'ACTIVE' THEN vp.id END),
    vp.verified_at,
    pr.reason,
    (count(*) OVER ())::int
  FROM public.payment_claims pc
  JOIN public.donor_profiles dp ON dp.id = pc.donor_profile_id
  LEFT JOIN public.verified_payments vp ON vp.claim_id = pc.id
  LEFT JOIN public.payment_reversals pr ON pr.verified_payment_id = vp.id
  WHERE (p_profile_id IS NULL OR pc.donor_profile_id = p_profile_id)
    AND (v_cycle IS NULL OR pc.cycle_id = v_cycle)
    AND (p_status IS NULL OR pc.status = p_status)
    AND (v_search IS NULL
         OR position(v_search IN lower(dp.full_name)) > 0
         OR position(v_search IN lower(COALESCE(dp.care_of, ''))) > 0
         OR position(v_search IN lower(COALESCE(dp.phone_number, ''))) > 0
         OR position(v_search IN lower(COALESCE(pc.reference_no, ''))) > 0
         OR position(v_search IN lower(COALESCE(dp.payment_ref, ''))) > 0)
  ORDER BY pc.created_at DESC, pc.id
  LIMIT p_limit OFFSET p_offset;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_claim_history(uuid, text, text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_claim_history(uuid, text, text, text, int, int) TO authenticated, service_role;
