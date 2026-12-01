-- get_public_campaign_stats: shares_taken follows the capacity helper, so taken + remaining = max_shares, always.
--
-- Problem (seen on staging after deactivating one 1-share profile): "Shares taken 5 / 4,000" next to "Shares
-- remaining 3,996" and "Total participants 4". The three figures used three different sources:
--   shares_taken       = the month's SNAPSHOT (cycle_commitments, effective shares): immutable, still counts a profile
--                        that was deactivated after the month started;
--   shares_remaining   = LEAST(campaign_remaining_shares(false), campaign_remaining_shares(true)): LIVE capacity
--                        (active profiles with an ACTIVE commitment), the same formula the gates use;
--   total_participants = LIVE count of the same profiles (ACTIVE commitment and is_active).
-- Only shares_taken disagreed.
--
-- Now there is ONE source: v_remaining = LEAST(campaign_remaining_shares(false), campaign_remaining_shares(true)) and
--   shares_remaining = v_remaining
--   shares_taken     = max_shares - v_remaining      (so taken + remaining = max_shares in every state)
-- The helper already encodes the deactivation rule: an UNPAID profile is deactivated now (its shares are free at once);
-- a profile VERIFIED this month is only scheduled for next month (is_active stays true until the month rolls), so its
-- shares still hold capacity this month and still count as taken. A queued increase for next month counts as taken as
-- soon as it is queued (it already reduced shares_remaining that way), and a queued decrease does not free anything
-- before the month rolls. Before the month is initialized the helper is the same live figure as before.
--
-- total_participants: unchanged. It counts commitments with status ACTIVE of profiles with is_active = true, exactly
-- the predicate allocated_shares() / next_allocated_shares() (inside the helper) use, so "active" means the same
-- thing for taken, remaining and participants.
--
-- shares_paid can never exceed shares_taken, by construction and by a clamp:
--   * it only sums the effective shares of snapshot rows whose profile STILL holds capacity (active profile, ACTIVE
--     commitment) and has a VERIFIED claim this month, so every paid share is also a share counted in the helper;
--     a login released with the verified override (profiles deactivated and detached, commitments ended) leaves taken
--     and therefore leaves paid in the same step (before this, paid kept it and could exceed taken);
--   * LEAST(paid, taken) as a last guard for data that was edited by hand (for example a snapshot larger than the live
--     commitment).
--
-- Same signature, same jsonb return type with the same 7 keys, same grants (anon and authenticated), no new function,
-- table or privilege: the grants guard (test 16) and the read-only check need no change. The client only displays
-- shares_taken (no computation of it exists in the app).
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
  v_remaining int;
  v_taken int;
  v_paid int := 0;
  v_participants int;
BEGIN
  SELECT * INTO v_info FROM public.campaign_info WHERE key = 'main_campaign';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Campaign info is not configured.';
  END IF;

  -- real capacity, same formula as the gates (never negative): what a new profile can register today
  v_remaining := LEAST(public.campaign_remaining_shares(false), public.campaign_remaining_shares(true));
  v_taken := GREATEST(v_info.max_shares - v_remaining, 0);

  IF EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = v_cycle AND initialization_status = 'INITIALIZED'
  ) THEN
    -- same rule as admin_dashboard_summary.shares_paid_this_cycle, limited to profiles that still hold capacity
    SELECT COALESCE(sum(e.eff_shares), 0)::int INTO v_paid
    FROM public.cycle_commitments cc
    CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
    WHERE cc.cycle_id = v_cycle
      AND EXISTS (
        SELECT 1
        FROM public.commitments c
        JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
        WHERE c.donor_profile_id = cc.donor_profile_id
          AND c.status = 'ACTIVE' AND dp.is_active = true
      )
      AND EXISTS (
        SELECT 1 FROM public.payment_claims pc
        WHERE pc.donor_profile_id = cc.donor_profile_id
          AND pc.cycle_id = cc.cycle_id
          AND pc.status = 'VERIFIED'
      );
    v_paid := LEAST(v_paid, v_taken);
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
    'shares_remaining', v_remaining,
    'total_participants', v_participants,
    'shares_paid', v_paid
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_campaign_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_campaign_stats() TO anon, authenticated;
