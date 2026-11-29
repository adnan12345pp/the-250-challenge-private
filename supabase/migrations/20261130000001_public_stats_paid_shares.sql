-- get_public_campaign_stats: a 7th key, shares_paid.
--
-- shares_paid = how many shares are PAID this month: the effective shares (latest share adjustment, else the snapshot)
-- of every profile of the current cycle that has a VERIFIED claim in that cycle. It is computed exactly like
-- admin_dashboard_summary.shares_paid_this_cycle. A PENDING or REJECTED claim does not count; a reversal turns the
-- claim into REVERSED, so it drops out again. 0 when the current cycle is not initialized (there are no snapshots yet).
-- One integer, no personal data. Same signature, same jsonb return type, same grants (anon and authenticated), no new
-- function, table or privilege: the grants guard (test 16) and the read-only check need no change.
--
-- The client reads the new key tolerantly (missing = no paid bar), so a frontend deployed before this migration works.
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
  v_paid int := 0;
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

    -- same rule as admin_dashboard_summary.shares_paid_this_cycle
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
    -- real capacity, same formula as the gates (never negative): what a new profile can register today
    'shares_remaining', LEAST(public.campaign_remaining_shares(false), public.campaign_remaining_shares(true)),
    'total_participants', v_participants,
    'shares_paid', v_paid
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_campaign_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_campaign_stats() TO anon, authenticated;
