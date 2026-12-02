-- admin_payment_queue can list an EARLIER month: a last parameter p_cycle_id (null or blank = the current month).
--
-- Why: after the month rolls, a claim still PENDING from the month before is no longer in the queue, which only ever
-- listed current_cycle_id(). The admin could see it (History) but had no screen to verify or reject it.
-- verify_payment_claim, reject_payment_claim, reverse_verified_payment and the two bulk functions already accept a
-- claim of any month (they check the claim's status, not its month) and are NOT changed here: what verification
-- means does not change. Everything they write carries the claim's own month, so a November claim verified in
-- December counts for November only (suite 24).
--
-- A new parameter changes the signature, so the old function is DROPPED and created again (keeping it would leave
-- two overloads that a call with named arguments could not tell apart). The result columns, the body and the grants
-- are the same as in 20261122000002; the only differences are the parameter, the month it selects and the format
-- check (the same one admin_cycle_overview uses). The old client keeps working: it does not send p_cycle_id.
-- The signature in supabase/tests/16_grants_guard.sql and supabase/ops/grants-check-readonly.sql is updated with it.
--
-- Tab counts of an earlier month need no change: admin_cycle_overview(p_cycle_id) already takes the month.
DROP FUNCTION IF EXISTS public.admin_payment_queue(text, text, boolean, int, int);

CREATE FUNCTION public.admin_payment_queue(
  p_status text DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_include_inactive boolean DEFAULT false,
  p_limit int DEFAULT 25,
  p_offset int DEFAULT 0,
  p_cycle_id text DEFAULT NULL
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
  v_cycle text := COALESCE(NULLIF(trim(COALESCE(p_cycle_id, '')), ''), public.current_cycle_id());
  v_search text := NULLIF(lower(trim(COALESCE(p_search, ''))), '');
  v_all boolean := COALESCE(p_include_inactive, false);
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF v_cycle !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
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

REVOKE ALL ON FUNCTION public.admin_payment_queue(text, text, boolean, int, int, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_payment_queue(text, text, boolean, int, int, text) TO authenticated, service_role;
