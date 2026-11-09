-- Migration 3: public stats, admin summary/lists, bulk actions, notifications, reminders.
-- Also tightens commitments.status (only 'ACTIVE' is ever written by live code).

-- ==============================================================================
-- 1. commitments.status cleanup
-- ==============================================================================
ALTER TABLE public.commitments DROP CONSTRAINT IF EXISTS commitments_status_check;
ALTER TABLE public.commitments
  ADD CONSTRAINT commitments_status_check CHECK (status IN ('ACTIVE', 'ENDED'));

-- ==============================================================================
-- 2. notifications
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  donor_profile_id uuid NULL REFERENCES public.donor_profiles(id),
  kind text NOT NULL CHECK (kind IN ('PAYMENT_VERIFIED', 'PAYMENT_REJECTED', 'REMINDER', 'ANNOUNCEMENT')),
  title text NOT NULL,
  body text NOT NULL,
  read_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_notifications_account_created
  ON public.notifications(account_id, created_at DESC);

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users view own notifications or admin views all"
  ON public.notifications
  FOR SELECT
  TO authenticated
  USING (account_id = auth.uid() OR public.is_admin());

-- Writes only through SECURITY DEFINER RPCs.
REVOKE ALL ON TABLE public.notifications FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.notifications FROM authenticated;

-- ==============================================================================
-- 3. get_public_campaign_stats (aggregate only, no personal data)
-- ==============================================================================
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
    SELECT COALESCE(sum(cc.committed_shares), 0)::int INTO v_taken
    FROM public.cycle_commitments cc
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

-- ==============================================================================
-- 4. admin_dashboard_summary
-- ==============================================================================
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

  SELECT COALESCE(sum(cc.committed_shares), 0)::int INTO v_paid
  FROM public.cycle_commitments cc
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

-- ==============================================================================
-- 5. Admin list RPCs
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.admin_list_profiles(
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_limit int DEFAULT 50,
  p_offset int DEFAULT 0
)
RETURNS TABLE (
  profile_id uuid,
  full_name text,
  care_of text,
  shares int,
  joined_at timestamptz,
  status text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_search text := NULLIF(lower(trim(COALESCE(p_search, ''))), '');
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_status IS NOT NULL AND p_status NOT IN ('ACTIVE', 'DEACTIVATED', 'DEACTIVATION_SCHEDULED') THEN
    RAISE EXCEPTION 'Invalid status filter. Expected ACTIVE, DEACTIVATED or DEACTIVATION_SCHEDULED.';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 200 THEN
    RAISE EXCEPTION 'Limit must be between 1 and 200.';
  END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'Offset must be 0 or greater.';
  END IF;

  RETURN QUERY
  SELECT q.pid, q.pname, q.pcare, q.pshares, q.pjoined, q.pstatus
  FROM (
    SELECT
      dp.id AS pid,
      dp.full_name AS pname,
      dp.care_of AS pcare,
      c.shares_count AS pshares,
      dp.created_at AS pjoined,
      (CASE
         WHEN NOT dp.is_active THEN 'DEACTIVATED'
         WHEN dp.deactivated_from_cycle IS NOT NULL THEN 'DEACTIVATION_SCHEDULED'
         ELSE 'ACTIVE'
       END)::text AS pstatus
    FROM public.donor_profiles dp
    LEFT JOIN public.commitments c
      ON c.donor_profile_id = dp.id AND c.status = 'ACTIVE'
    WHERE v_search IS NULL
       OR position(v_search IN lower(dp.full_name)) > 0
       OR position(v_search IN lower(COALESCE(dp.care_of, ''))) > 0
  ) q
  WHERE p_status IS NULL OR q.pstatus = p_status
  ORDER BY q.pjoined DESC, q.pid
  LIMIT p_limit OFFSET p_offset;
END;
$$;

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
      cc.committed_shares AS pshares,
      cc.expected_amount AS pamount,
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

CREATE OR REPLACE FUNCTION public.admin_payment_history(
  p_search text DEFAULT NULL,
  p_limit int DEFAULT 50,
  p_offset int DEFAULT 0
)
RETURNS TABLE (
  claim_id uuid,
  profile_id uuid,
  full_name text,
  care_of text,
  cycle_id text,
  claimed_amount numeric(12,2),
  payment_method text,
  reference_no text,
  status text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_search text := NULLIF(lower(trim(COALESCE(p_search, ''))), '');
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 200 THEN
    RAISE EXCEPTION 'Limit must be between 1 and 200.';
  END IF;
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'Offset must be 0 or greater.';
  END IF;

  RETURN QUERY
  SELECT pc.id, dp.id, dp.full_name, dp.care_of, pc.cycle_id, pc.claimed_amount,
         pc.payment_method, pc.reference_no, pc.status, pc.created_at
  FROM public.payment_claims pc
  JOIN public.donor_profiles dp ON dp.id = pc.donor_profile_id
  WHERE v_search IS NULL
     OR position(v_search IN lower(dp.full_name)) > 0
     OR position(v_search IN lower(COALESCE(dp.care_of, ''))) > 0
  ORDER BY pc.created_at DESC, pc.id
  LIMIT p_limit OFFSET p_offset;
END;
$$;

-- ==============================================================================
-- 6. Bulk RPCs (delegate to the single-claim functions, one subtransaction per id)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.bulk_verify_claims(
  p_claim_ids uuid[],
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_requested int := 0;
  v_ok int := 0;
  v_skipped uuid[] := '{}';
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_claim_ids IS NULL THEN
    RAISE EXCEPTION 'Claim IDs are required.';
  END IF;

  FOR v_id IN
    SELECT DISTINCT x FROM unnest(p_claim_ids) AS x WHERE x IS NOT NULL ORDER BY x
  LOOP
    v_requested := v_requested + 1;
    BEGIN
      PERFORM public.verify_payment_claim(v_id, p_notes);
      v_ok := v_ok + 1;
    EXCEPTION WHEN OTHERS THEN
      v_skipped := array_append(v_skipped, v_id);
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'requested', v_requested,
    'succeeded', v_ok,
    'skipped', cardinality(v_skipped),
    'skipped_ids', to_jsonb(v_skipped)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.bulk_reject_claims(
  p_claim_ids uuid[],
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_requested int := 0;
  v_ok int := 0;
  v_skipped uuid[] := '{}';
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_claim_ids IS NULL THEN
    RAISE EXCEPTION 'Claim IDs are required.';
  END IF;

  FOR v_id IN
    SELECT DISTINCT x FROM unnest(p_claim_ids) AS x WHERE x IS NOT NULL ORDER BY x
  LOOP
    v_requested := v_requested + 1;
    BEGIN
      PERFORM public.reject_payment_claim(v_id, p_reason);
      v_ok := v_ok + 1;
    EXCEPTION WHEN OTHERS THEN
      v_skipped := array_append(v_skipped, v_id);
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'requested', v_requested,
    'succeeded', v_ok,
    'skipped', cardinality(v_skipped),
    'skipped_ids', to_jsonb(v_skipped)
  );
END;
$$;

-- ==============================================================================
-- 7. Notification RPCs
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.admin_send_notification(
  p_audience text,
  p_profile_ids uuid[],
  p_title text,
  p_body text
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_title text := trim(COALESCE(p_title, ''));
  v_body text := trim(COALESCE(p_body, ''));
  v_count int;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF p_audience IS NULL OR p_audience NOT IN ('ALL', 'SELECTED') THEN
    RAISE EXCEPTION 'Invalid audience. Expected ALL or SELECTED.';
  END IF;
  IF char_length(v_title) < 1 OR char_length(v_title) > 120 THEN
    RAISE EXCEPTION 'Title is required (max 120 characters).';
  END IF;
  IF char_length(v_body) < 1 OR char_length(v_body) > 1000 THEN
    RAISE EXCEPTION 'Body is required (max 1000 characters).';
  END IF;

  IF p_audience = 'ALL' THEN
    INSERT INTO public.notifications (account_id, kind, title, body)
    SELECT DISTINCT dp.account_id, 'ANNOUNCEMENT', v_title, v_body
    FROM public.donor_profiles dp
    WHERE dp.account_id IS NOT NULL;
  ELSE
    IF p_profile_ids IS NULL OR cardinality(p_profile_ids) = 0 THEN
      RAISE EXCEPTION 'Profile IDs are required when audience is SELECTED.';
    END IF;
    INSERT INTO public.notifications (account_id, kind, title, body)
    SELECT DISTINCT dp.account_id, 'ANNOUNCEMENT', v_title, v_body
    FROM public.donor_profiles dp
    WHERE dp.account_id IS NOT NULL
      AND dp.id = ANY (p_profile_ids);
  END IF;
  GET DIAGNOSTICS v_count = ROW_COUNT;

  INSERT INTO public.audit_logs (actor_id, action, target_type, target_id, details)
  VALUES (auth.uid(), 'ADMIN_SEND_NOTIFICATION', 'NOTIFICATION', p_audience,
          jsonb_build_object('audience', p_audience, 'recipients', v_count, 'title', v_title,
                             'actor_role', COALESCE(auth.role(), 'service_role')));

  RETURN v_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_notification_read(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  UPDATE public.notifications
  SET read_at = COALESCE(read_at, now())
  WHERE id = p_id AND account_id = auth.uid();

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Notification not found or unauthorized.';
  END IF;

  RETURN jsonb_build_object('success', true, 'id', p_id);
END;
$$;

-- ==============================================================================
-- 8. verify_payment_claim / reject_payment_claim: add notification (behaviour otherwise unchanged)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.verify_payment_claim(
  p_claim_id uuid,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_claim public.payment_claims%ROWTYPE;
  v_verified_id uuid;
  v_account_id uuid;
  v_label text;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  IF p_claim_id IS NULL THEN
    RAISE EXCEPTION 'Claim ID is required.';
  END IF;

  SELECT * INTO v_claim FROM public.payment_claims WHERE id = p_claim_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment claim not found.'; END IF;

  IF v_claim.status != 'PENDING' THEN
    RAISE EXCEPTION 'Claim cannot be verified because status is %.', v_claim.status;
  END IF;

  UPDATE public.payment_claims
  SET status = 'VERIFIED', updated_at = now()
  WHERE id = p_claim_id;

  INSERT INTO public.verified_payments (
    claim_id, donor_profile_id, cycle_id, verified_amount, status, verified_by, notes
  ) VALUES (
    v_claim.id, v_claim.donor_profile_id, v_claim.cycle_id, v_claim.claimed_amount, 'ACTIVE', auth.uid(), p_notes
  ) RETURNING id INTO v_verified_id;

  SELECT dp.account_id INTO v_account_id
  FROM public.donor_profiles dp WHERE dp.id = v_claim.donor_profile_id;

  IF v_account_id IS NOT NULL THEN
    v_label := trim(to_char(to_date(v_claim.cycle_id || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
    INSERT INTO public.notifications (account_id, donor_profile_id, kind, title, body)
    VALUES (v_account_id, v_claim.donor_profile_id, 'PAYMENT_VERIFIED', 'Payment verified',
            format('Your payment of ₹%s for %s has been verified. Thank you.', v_claim.claimed_amount, v_label));
  END IF;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'VERIFY_PAYMENT_CLAIM', 'PAYMENT_CLAIM', p_claim_id::text,
    jsonb_build_object(
      'verified_payment_id', v_verified_id,
      'amount', v_claim.claimed_amount,
      'actor_role', COALESCE(auth.role(), 'service_role')
    )
  );

  RETURN jsonb_build_object('success', true, 'verified_payment_id', v_verified_id);
END;
$$;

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

-- ==============================================================================
-- 9. admin_send_reminders
--    Only NOT_PAID / REJECTED (REVERSED counts as NOT_PAID) profiles are reminded.
--    Skipped profiles are reported with a reason.
--    Real Web Push sending is not part of this migration.
-- ==============================================================================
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

    SELECT dp.account_id INTO v_account FROM public.donor_profiles dp WHERE dp.id = v_id;
    IF NOT FOUND THEN
      v_reason := 'NOT_FOUND';
    ELSE
      SELECT cc.expected_amount INTO v_amount
      FROM public.cycle_commitments cc
      WHERE cc.cycle_id = p_cycle_id AND cc.donor_profile_id = v_id;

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

-- ==============================================================================
-- 10. Grants
-- ==============================================================================
REVOKE ALL ON FUNCTION public.get_public_campaign_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_campaign_stats() TO anon, authenticated;

REVOKE ALL ON FUNCTION public.admin_dashboard_summary() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_dashboard_summary() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.admin_list_profiles(text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_profiles(text, text, int, int) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.admin_list_payments(text, text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_payments(text, text, text, int, int) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.admin_payment_history(text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_payment_history(text, int, int) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.bulk_verify_claims(uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bulk_verify_claims(uuid[], text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.bulk_reject_claims(uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bulk_reject_claims(uuid[], text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.admin_send_notification(text, uuid[], text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_send_notification(text, uuid[], text, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.mark_notification_read(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_notification_read(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.admin_send_reminders(text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_send_reminders(text, uuid[]) TO authenticated, service_role;

-- Re-assert existing grants on the two replaced functions (signatures unchanged)
REVOKE ALL ON FUNCTION public.verify_payment_claim(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_payment_claim(uuid, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.reject_payment_claim(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_payment_claim(uuid, text) TO authenticated, service_role;
