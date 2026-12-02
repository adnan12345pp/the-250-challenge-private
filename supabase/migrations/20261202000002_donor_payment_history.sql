-- get_my_payment_history: a donor reads their own payment reports (owner decision, 2 Dec 2026; replaces the earlier
-- rule "no payment history for users").
--
-- WHOSE claims: only claims of profiles whose account_id = auth.uid(). That includes deactivated members of the
-- login. A profile released from the login (account_id NULL, see release_login_core) is no longer the caller's and
-- drops out by the same condition. Asking for a profile that is not the caller's raises the same message as
-- get_my_current_status, so nothing is learned about it.
--
-- WHAT is returned: claim id, member (id, name, care of), month, amount, status, the verified date (VERIFIED only)
-- and the reason (REJECTED: the rejection reason; REVERSED: the reversal reason; the donor already sees these on the
-- status card). Never the UPI transaction ID, the payment reference, notes, receipt url, payer or who handled it.
--
-- Result: { total, months, items }.
--   items  = newest first (month, then the time it was reported), one page of p_limit (default 50, at most 100)
--   total  = how many match the member and month asked for
--   months = every month that has an entry for the member asked for (all members when none), newest first; it does
--            not depend on p_cycle_id, so the month chooser keeps its choices while one month is shown
CREATE FUNCTION public.get_my_payment_history(
  p_profile_id uuid DEFAULT NULL,
  p_cycle_id text DEFAULT NULL,
  p_limit int DEFAULT 50,
  p_offset int DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_cycle text := NULLIF(btrim(COALESCE(p_cycle_id, '')), '');
  v_result jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;
  IF v_cycle IS NOT NULL AND v_cycle !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
    RAISE EXCEPTION 'Limit must be between 1 and 100.';
  END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'Offset must be 0 or greater.';
  END IF;
  IF p_profile_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.donor_profiles WHERE id = p_profile_id AND account_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Profile not found or unauthorized.';
  END IF;

  WITH mine AS (
    SELECT pc.id, pc.donor_profile_id, dp.full_name, dp.care_of, pc.cycle_id, pc.claimed_amount, pc.status,
           pc.created_at, pc.rejection_reason
    FROM public.payment_claims pc
    JOIN public.donor_profiles dp ON dp.id = pc.donor_profile_id
    WHERE dp.account_id = v_uid
      AND (p_profile_id IS NULL OR dp.id = p_profile_id)
  ),
  matching AS (
    SELECT * FROM mine WHERE v_cycle IS NULL OR mine.cycle_id = v_cycle
  ),
  page AS (
    SELECT * FROM matching ORDER BY cycle_id DESC, created_at DESC, id LIMIT p_limit OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM matching),
    'months', COALESCE((SELECT jsonb_agg(m.cycle_id ORDER BY m.cycle_id DESC) FROM (SELECT DISTINCT cycle_id FROM mine) m), '[]'::jsonb),
    'items', COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'claim_id', p.id,
          'profile_id', p.donor_profile_id,
          'full_name', p.full_name,
          'care_of', p.care_of,
          'cycle_id', p.cycle_id,
          'amount', p.claimed_amount,
          'status', p.status,
          'verified_at', CASE WHEN p.status = 'VERIFIED' THEN vp.verified_at END,
          'reason', CASE p.status WHEN 'REJECTED' THEN p.rejection_reason WHEN 'REVERSED' THEN pr.reason END
        )
        ORDER BY p.cycle_id DESC, p.created_at DESC, p.id
      )
      FROM page p
      LEFT JOIN public.verified_payments vp ON vp.claim_id = p.id
      LEFT JOIN public.payment_reversals pr ON pr.verified_payment_id = vp.id
    ), '[]'::jsonb)
  ) INTO v_result;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_payment_history(uuid, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_payment_history(uuid, text, int, int) TO authenticated;
