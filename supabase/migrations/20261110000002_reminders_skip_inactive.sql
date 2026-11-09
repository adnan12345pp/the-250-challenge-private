-- admin_send_reminders: also skip deactivated profiles (reason DEACTIVATED).
-- Deactivated = is_active = false, OR a scheduled deactivation whose effective cycle
-- has been reached (deactivated_from_cycle <= p_cycle_id). A scheduled deactivation
-- for a later cycle does not stop reminders for the current one.
-- Signature, return shape, audit row and notification text are unchanged.
-- DEACTIVATED has the lowest precedence: CLAIM_PENDING / CLAIM_VERIFIED win when both apply.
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
  v_active boolean;
  v_deact_from text;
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

    SELECT dp.account_id, dp.is_active, dp.deactivated_from_cycle
    INTO v_account, v_active, v_deact_from
    FROM public.donor_profiles dp WHERE dp.id = v_id;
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
        ELSIF v_active = false OR (v_deact_from IS NOT NULL AND v_deact_from <= p_cycle_id) THEN
          v_reason := 'DEACTIVATED';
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

REVOKE ALL ON FUNCTION public.admin_send_reminders(text, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_send_reminders(text, uuid[]) TO authenticated, service_role;
