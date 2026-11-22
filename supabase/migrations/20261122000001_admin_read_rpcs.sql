-- Admin read RPCs for the Stage 3 screens (verification queue, dashboard, profiles, history).
--
-- The older admin_list_payments / admin_list_profiles / admin_payment_history stay as they are (tests and callers
-- depend on their columns). The new RPCs add what the screens need and the old ones cannot give:
-- phone, claim time, claimed amount, verified_payment_id (for reversal), a REVERSED state, a deactivated label,
-- search by UTR / payment_ref / phone, total_count for paging, and duplicate-UTR information.
--
-- All reads: SECURITY DEFINER, fixed search_path, admin (or service_role) only, nothing granted to anon.
-- payment_ref and the UTR are hints for the admin, never proof: nothing here approves anything.
--
-- ONE row source (_admin_cycle_rows) feeds the queue and the overview, so the counts on the tabs and the totals
-- on the dashboard can never disagree.
--
-- "counted" rule (business rule 3 of the Stage 3 plan): a profile that was deactivated unpaid mid-month keeps its
-- immutable snapshot, but it is not counted (hidden from the queue by default, not part of "expected") unless it
-- has a PENDING or VERIFIED claim.

-- ==============================================================================
-- 1. _admin_cycle_rows: one row per profile in the cycle snapshot (internal)
-- ==============================================================================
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
    SELECT pc.id, pc.status, pc.claimed_amount, pc.reference_no, pc.created_at, pc.notes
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

-- ==============================================================================
-- 2. admin_payment_queue: the verification queue for the CURRENT cycle
-- ==============================================================================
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
    r.claim_notes, r.verified_payment_id, r.utr_other_claims,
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

-- ==============================================================================
-- 3. admin_cycle_overview: dashboard numbers and cycle status
-- ==============================================================================
-- Returns jsonb { cycle, totals, cron }.
--   expected  = effective amounts of the counted profiles of the cycle
--   collected = ACTIVE verified payments of the cycle, whatever happens to the profile afterwards
-- The cron block reads cron.job_run_details when pg_cron exists (hosted); where it does not (local) or cannot
-- be read it says available = false. Nothing here proves a job ran; it only reports what the table says.
CREATE OR REPLACE FUNCTION public.admin_cycle_overview(p_cycle_id text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cycle text := COALESCE(NULLIF(trim(COALESCE(p_cycle_id, '')), ''), public.current_cycle_id());
  v_row public.campaign_cycles%ROWTYPE;
  v_exists boolean;
  v_init_at timestamptz;
  v_init_source text;
  v_expected numeric(12,2);
  v_collected numeric(12,2);
  v_participants int;
  v_shares int;
  v_hidden int;
  v_pend_n int; v_pend_amt numeric(12,2);
  v_ver_n int;
  v_rej_n int;
  v_unp_n int; v_unp_amt numeric(12,2);
  v_snapshots int;
  v_cron jsonb := jsonb_build_object('available', false, 'job_found', false,
                                     'last_run_at', NULL, 'last_status', NULL, 'last_message', NULL);
  v_job_found boolean;
  v_t timestamptz;
  v_s text;
  v_m text;
BEGIN
  IF NOT (public.is_admin() OR auth.role() = 'service_role') THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;
  IF v_cycle !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;

  SELECT * INTO v_row FROM public.campaign_cycles WHERE id = v_cycle;
  v_exists := FOUND;

  SELECT a.created_at, a.details ->> 'source' INTO v_init_at, v_init_source
  FROM public.audit_logs a
  WHERE a.action = 'INITIALIZE_CYCLE' AND a.target_id = v_cycle
  ORDER BY a.created_at DESC
  LIMIT 1;

  SELECT
    COALESCE(sum(r.expected_amount) FILTER (WHERE r.counted), 0),
    count(*) FILTER (WHERE r.counted),
    COALESCE(sum(r.shares) FILTER (WHERE r.counted), 0),
    count(*) FILTER (WHERE NOT r.counted),
    count(*) FILTER (WHERE r.counted AND r.payment_status = 'PENDING'),
    COALESCE(sum(r.expected_amount) FILTER (WHERE r.counted AND r.payment_status = 'PENDING'), 0),
    count(*) FILTER (WHERE r.counted AND r.payment_status = 'VERIFIED'),
    count(*) FILTER (WHERE r.counted AND r.payment_status = 'REJECTED'),
    count(*) FILTER (WHERE r.counted AND r.payment_status IN ('NOT_PAID', 'REVERSED')),
    COALESCE(sum(r.expected_amount) FILTER (WHERE r.counted AND r.payment_status IN ('NOT_PAID', 'REVERSED')), 0),
    count(*)
  INTO v_expected, v_participants, v_shares, v_hidden, v_pend_n, v_pend_amt, v_ver_n, v_rej_n, v_unp_n, v_unp_amt, v_snapshots
  FROM public._admin_cycle_rows(v_cycle) r;

  SELECT COALESCE(sum(vp.verified_amount), 0)::numeric(12,2) INTO v_collected
  FROM public.verified_payments vp
  WHERE vp.status = 'ACTIVE' AND vp.cycle_id = v_cycle;

  IF to_regclass('cron.job_run_details') IS NOT NULL AND to_regclass('cron.job') IS NOT NULL THEN
    BEGIN
      EXECUTE $q$SELECT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'ensure-current-cycle')$q$ INTO v_job_found;
      EXECUTE $q$SELECT d.start_time, d.status, d.return_message
                  FROM cron.job_run_details d
                  JOIN cron.job j ON j.jobid = d.jobid
                  WHERE j.jobname = 'ensure-current-cycle'
                  ORDER BY d.start_time DESC
                  LIMIT 1$q$ INTO v_t, v_s, v_m;
      v_cron := jsonb_build_object('available', true, 'job_found', COALESCE(v_job_found, false),
                                   'last_run_at', v_t, 'last_status', v_s, 'last_message', left(v_m, 200));
    EXCEPTION WHEN OTHERS THEN
      v_cron := jsonb_build_object('available', false, 'job_found', false,
                                   'last_run_at', NULL, 'last_status', NULL, 'last_message', NULL);
    END;
  END IF;

  RETURN jsonb_build_object(
    'cycle', jsonb_build_object(
      'id', v_cycle,
      'exists', v_exists,
      'initialization_status', CASE WHEN v_exists THEN v_row.initialization_status ELSE NULL END,
      'is_active', CASE WHEN v_exists THEN v_row.is_active ELSE NULL END,
      'due_date', CASE WHEN v_exists THEN v_row.due_date ELSE NULL END,
      'claims_open', public.claim_cycle_is_open(v_cycle),
      'is_current', v_cycle = public.current_cycle_id(),
      'initialized_at', v_init_at,
      'initialized_by', v_init_source,
      'snapshots', v_snapshots
    ),
    'totals', jsonb_build_object(
      'expected_amount', v_expected,
      'collected_amount', v_collected,
      'participants', v_participants,
      'shares', v_shares,
      'hidden_deactivated', v_hidden,
      'pending_count', v_pend_n,
      'pending_amount', v_pend_amt,
      'verified_count', v_ver_n,
      'rejected_count', v_rej_n,
      'unpaid_count', v_unp_n,
      'unpaid_amount', v_unp_amt
    ),
    'cron', v_cron
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_cycle_overview(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_cycle_overview(text) TO authenticated, service_role;

-- ==============================================================================
-- 4. admin_profile_directory: profiles with phone and reference
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.admin_profile_directory(
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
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
  next_shares int,
  status text,
  joined_at timestamptz,
  has_login boolean,
  login_profile_count int,
  total_count int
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
  SELECT q.pid, q.pname, q.pcare, q.pphone, q.pref, q.pshares, q.pnext, q.pstatus, q.pjoined, q.plogin, q.pcount,
         (count(*) OVER ())::int
  FROM (
    SELECT
      dp.id AS pid,
      dp.full_name AS pname,
      dp.care_of AS pcare,
      dp.phone_number AS pphone,
      dp.payment_ref AS pref,
      c.shares_count AS pshares,
      c.next_shares_count AS pnext,
      (CASE
         WHEN NOT dp.is_active THEN 'DEACTIVATED'
         WHEN dp.deactivated_from_cycle IS NOT NULL THEN 'DEACTIVATION_SCHEDULED'
         ELSE 'ACTIVE'
       END)::text AS pstatus,
      dp.created_at AS pjoined,
      (dp.account_id IS NOT NULL) AS plogin,
      (CASE
         WHEN dp.account_id IS NULL THEN 0
         ELSE (SELECT count(*) FROM public.donor_profiles o WHERE o.account_id = dp.account_id)
       END)::int AS pcount
    FROM public.donor_profiles dp
    LEFT JOIN public.commitments c ON c.donor_profile_id = dp.id AND c.status = 'ACTIVE'
  ) q
  WHERE (p_status IS NULL OR q.pstatus = p_status)
    AND (v_search IS NULL
         OR position(v_search IN lower(q.pname)) > 0
         OR position(v_search IN lower(COALESCE(q.pcare, ''))) > 0
         OR position(v_search IN lower(COALESCE(q.pphone, ''))) > 0
         OR position(v_search IN lower(COALESCE(q.pref, ''))) > 0)
  ORDER BY q.pname, q.pid
  LIMIT p_limit OFFSET p_offset;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_profile_directory(text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_profile_directory(text, text, int, int) TO authenticated, service_role;

-- ==============================================================================
-- 5. admin_claim_history: every claim, all cycles and statuses
-- ==============================================================================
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
