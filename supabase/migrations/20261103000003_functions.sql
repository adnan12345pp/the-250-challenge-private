-- ==============================================================================
-- Migration: 20261103000003_functions.sql
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- Stage 2: Database Foundation — Triggers & Security Definer RPCs
-- ==============================================================================
-- Description:
-- Implements immutable ledger triggers and authoritative SECURITY DEFINER RPC
-- functions for donor workflows, administrative oversight, and financial controls.
-- All write operations adhere strictly to the approved Stage 1 Specification.
-- ==============================================================================

-- ==============================================================================
-- SECTION 1: IMMUTABILITY TRIGGERS
-- ==============================================================================

-- Trigger Function: Enforce Append-Only / Immutable Tables
CREATE OR REPLACE FUNCTION public.enforce_table_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  RAISE EXCEPTION 'Table % is strictly append-only and immutable. UPDATE or DELETE operations are forbidden.', TG_TABLE_NAME;
END;
$$;

-- Protect cycle_commitments snapshots
DROP TRIGGER IF EXISTS trg_immutable_cycle_commitments ON public.cycle_commitments;
CREATE TRIGGER trg_immutable_cycle_commitments
  BEFORE UPDATE OR DELETE ON public.cycle_commitments
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_table_immutability();

-- Protect payment_reversals audit ledger
DROP TRIGGER IF EXISTS trg_immutable_payment_reversals ON public.payment_reversals;
CREATE TRIGGER trg_immutable_payment_reversals
  BEFORE UPDATE OR DELETE ON public.payment_reversals
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_table_immutability();

-- Protect audit_logs
DROP TRIGGER IF EXISTS trg_immutable_audit_logs ON public.audit_logs;
CREATE TRIGGER trg_immutable_audit_logs
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_table_immutability();


-- ==============================================================================
-- SECTION 2: DONOR WORKFLOW FUNCTIONS
-- ==============================================================================

-- Helper Function: Canonical Payment Reference Normalization
-- Normalizes transaction references to uppercase with all whitespace stripped
CREATE OR REPLACE FUNCTION public.normalize_payment_reference(p_reference text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $$
  SELECT upper(regexp_replace(trim(COALESCE(p_reference, '')), '\s+', '', 'g'));
$$;

-- RPC: Get Donor Payment Instructions (Authenticated Donors Only)
CREATE OR REPLACE FUNCTION public.get_payment_instructions()
RETURNS TABLE (
  bank_account_name text,
  bank_account_no text,
  bank_ifsc text,
  upi_id text,
  upi_qr_url text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
STABLE
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required to view payment instructions.';
  END IF;

  RETURN QUERY
  SELECT p.bank_account_name, p.bank_account_no, p.bank_ifsc, p.upi_id, p.upi_qr_url
  FROM public.payment_instructions p
  WHERE p.key = 'main_campaign';
END;
$$;

REVOKE ALL ON FUNCTION public.get_payment_instructions() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_payment_instructions() TO authenticated;


-- RPC: Update Donor Profile (Protected Columns Guarded)
CREATE OR REPLACE FUNCTION public.update_donor_profile(
  p_profile_id uuid,
  p_full_name text,
  p_phone_number text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_account_id uuid;
BEGIN
  -- Explicitly reject unauthenticated callers
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  SELECT account_id INTO v_account_id
  FROM public.donor_profiles
  WHERE id = p_profile_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Donor profile not found.';
  END IF;

  -- NULL-safe ownership check: rejects unclaimed profiles (account_id IS NULL)
  -- and profiles owned by other accounts, unless caller is an admin
  IF (v_account_id IS DISTINCT FROM auth.uid()) AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: You do not own this profile.';
  END IF;

  IF char_length(trim(p_full_name)) < 2 THEN
    RAISE EXCEPTION 'Full name must be at least 2 characters.';
  END IF;

  IF p_phone_number !~ '^\+?[0-9]{10,15}$' THEN
    RAISE EXCEPTION 'Invalid phone number format.';
  END IF;

  UPDATE public.donor_profiles
  SET full_name = trim(p_full_name),
      phone_number = trim(p_phone_number),
      updated_at = now()
  WHERE id = p_profile_id;

  RETURN jsonb_build_object('success', true, 'profile_id', p_profile_id);
END;
$$;

REVOKE ALL ON FUNCTION public.update_donor_profile(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_donor_profile(uuid, text, text) TO authenticated;


-- RPC: Commit Shares (Enforces 4,000 Share Cap Globally)
-- Handles initial commitments and scheduling of share changes for future cycles
CREATE OR REPLACE FUNCTION public.commit_shares(
  p_donor_profile_id uuid,
  p_shares_count int
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_current_cycle text;
  v_next_cycle text;
  v_target_cycle text;
  v_conclude_active_at text;
  v_allocated int;
  v_reserved int;
  v_allocated_next int;
  v_reserved_next int;
  v_commitment_id uuid;
  v_waitlist_id uuid;
  v_existing_active public.commitments%ROWTYPE;
  v_snap_cid uuid;
  v_snap_shares int;
  v_snap_amount numeric;
  v_last_snap_cycle text;
  v_new_end_cycle text;
  v_next_snap_cid uuid;
  v_next_snap_shares int;
  v_next_snap_amount numeric;
BEGIN
  -- Validate caller owns profile and profile is active
  IF NOT EXISTS (
    SELECT 1 FROM public.donor_profiles
    WHERE id = p_donor_profile_id AND account_id = auth.uid() AND is_active = true
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Invalid, inactive, or unowned donor profile.';
  END IF;

  IF p_shares_count < 1 OR p_shares_count > 4000 THEN
    RAISE EXCEPTION 'Shares count must be between 1 and 4,000.';
  END IF;

  -- Global mutex lock: Ensure row exists and is locked FOR UPDATE
  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Critical: Campaign settings lock row (key: main_campaign) is missing. Cannot acquire capacity lock.';
  END IF;

  v_current_cycle := to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM');
  v_next_cycle := to_char((now() AT TIME ZONE 'Asia/Kolkata') + INTERVAL '1 month', 'YYYY-MM');

  -- Check if donor already has an ACTIVE commitment
  SELECT * INTO v_existing_active
  FROM public.commitments
  WHERE donor_profile_id = p_donor_profile_id AND status = 'ACTIVE'
  FOR UPDATE;

  IF v_existing_active.id IS NOT NULL THEN
    -- Donor already has an active commitment
    IF v_existing_active.shares_count = p_shares_count THEN
      RETURN jsonb_build_object(
        'success', true,
        'status', 'COMMITTED',
        'commitment_id', v_existing_active.id,
        'shares', p_shares_count,
        'message', 'Donor profile already has an active commitment with this share count.'
      );
    END IF;

    -- Share count change:
    -- If next cycle or future cycles already have an immutable snapshot for this donor,
    -- or are already initialized, advance v_target_cycle past all initialized cycles
    v_target_cycle := v_next_cycle;
    v_conclude_active_at := v_current_cycle;

    SELECT max(cycle_id) INTO v_last_snap_cycle
    FROM public.cycle_commitments
    WHERE donor_profile_id = p_donor_profile_id AND cycle_id >= v_next_cycle;

    IF v_last_snap_cycle IS NOT NULL THEN
      v_conclude_active_at := v_last_snap_cycle;
      v_target_cycle := to_char(to_date(v_last_snap_cycle || '-01', 'YYYY-MM-DD') + INTERVAL '1 month', 'YYYY-MM');
    END IF;

    -- Advance v_target_cycle past any cycle that is already initialized
    WHILE EXISTS (
      SELECT 1 FROM public.campaign_cycles
      WHERE id = v_target_cycle AND initialization_status = 'INITIALIZED'
    ) LOOP
      v_target_cycle := to_char(to_date(v_target_cycle || '-01', 'YYYY-MM-DD') + INTERVAL '1 month', 'YYYY-MM');
    END LOOP;

    v_conclude_active_at := to_char(to_date(v_target_cycle || '-01', 'YYYY-MM-DD') - INTERVAL '1 month', 'YYYY-MM');

    -- Calculate capacity for v_target_cycle
    SELECT COALESCE(sum(shares_count), 0) INTO v_allocated_next
    FROM public.commitments
    WHERE status IN ('ACTIVE', 'SCHEDULED')
      AND donor_profile_id != p_donor_profile_id
      AND start_cycle_id <= v_target_cycle
      AND (end_cycle_id IS NULL OR end_cycle_id >= v_target_cycle);

    SELECT COALESCE(sum(requested_shares), 0) INTO v_reserved_next
    FROM public.waitlist
    WHERE status = 'OFFERED'
      AND donor_profile_id != p_donor_profile_id
      AND target_cycle_id = v_target_cycle
      AND invitation_expires_at > now();

    IF (v_allocated_next + v_reserved_next + p_shares_count) <= 4000 THEN
      -- Mark current active commitment to conclude at v_conclude_active_at
      UPDATE public.commitments
      SET end_cycle_id = v_conclude_active_at
      WHERE id = v_existing_active.id;

      -- For any scheduled commitments with existing snapshots: cap their end_cycle_id to their last snapshot cycle
      UPDATE public.commitments c
      SET end_cycle_id = sub.max_c
      FROM (
        SELECT commitment_id, max(cycle_id) AS max_c
        FROM public.cycle_commitments
        WHERE donor_profile_id = p_donor_profile_id
        GROUP BY commitment_id
      ) sub
      WHERE c.id = sub.commitment_id
        AND c.donor_profile_id = p_donor_profile_id
        AND c.status = 'SCHEDULED'
        AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

      -- Deactivate any previously pending scheduled commitment for target cycle or beyond that has NO snapshots
      UPDATE public.commitments
      SET status = 'DEACTIVATED', deactivated_at = now()
      WHERE donor_profile_id = p_donor_profile_id
        AND status = 'SCHEDULED'
        AND start_cycle_id >= v_target_cycle
        AND NOT EXISTS (
          SELECT 1 FROM public.cycle_commitments cs
          WHERE cs.commitment_id = commitments.id
        );

      -- Create replacement SCHEDULED commitment effective target cycle
      INSERT INTO public.commitments (
        donor_profile_id, shares_count, status, start_cycle_id, end_cycle_id
      ) VALUES (
        p_donor_profile_id, p_shares_count, 'SCHEDULED', v_target_cycle, NULL
      ) RETURNING id INTO v_commitment_id;

      INSERT INTO public.audit_logs (
        actor_id, action, target_type, target_id, details
      ) VALUES (
        auth.uid(), 'SCHEDULE_COMMITMENT_CHANGE', 'COMMITMENT', v_commitment_id::text,
        jsonb_build_object(
          'previous_commitment_id', v_existing_active.id,
          'old_shares', v_existing_active.shares_count,
          'new_shares', p_shares_count,
          'effective_cycle', v_target_cycle,
          'conclude_active_at', v_conclude_active_at
        )
      );

      RETURN jsonb_build_object(
        'success', true,
        'status', 'SCHEDULED',
        'commitment_id', v_commitment_id,
        'effective_cycle', v_target_cycle
      );
    ELSE
      -- Capacity exhausted in target cycle: place on waitlist for target cycle
      INSERT INTO public.waitlist (
        donor_profile_id, requested_shares, target_cycle_id, status
      ) VALUES (
        p_donor_profile_id, p_shares_count, v_target_cycle, 'WAITING'
      ) RETURNING id INTO v_waitlist_id;

      RETURN jsonb_build_object(
        'success', true,
        'status', 'WAITLISTED',
        'waitlist_id', v_waitlist_id,
        'target_cycle', v_target_cycle
      );
    END IF;
  ELSE
    -- Donor does not currently have an active commitment: commit for current cycle
    -- Exclude any replaceable scheduled commitments or reservations belonging to this donor
    SELECT COALESCE(sum(shares_count), 0) INTO v_allocated
    FROM public.commitments
    WHERE status IN ('ACTIVE', 'SCHEDULED')
      AND donor_profile_id != p_donor_profile_id
      AND start_cycle_id <= v_current_cycle
      AND (end_cycle_id IS NULL OR end_cycle_id >= v_current_cycle);

    SELECT COALESCE(sum(requested_shares), 0) INTO v_reserved
    FROM public.waitlist
    WHERE status = 'OFFERED'
      AND donor_profile_id != p_donor_profile_id
      AND target_cycle_id = v_current_cycle
      AND invitation_expires_at > now();

    IF (v_allocated + v_reserved + p_shares_count) <= 4000 THEN
      -- Check if donor already has a snapshot in the current cycle
      SELECT commitment_id, committed_shares, expected_amount
      INTO v_snap_cid, v_snap_shares, v_snap_amount
      FROM public.cycle_commitments
      WHERE cycle_id = v_current_cycle AND donor_profile_id = p_donor_profile_id;

      IF v_snap_cid IS NOT NULL THEN
        IF v_snap_shares != p_shares_count THEN
          RAISE EXCEPTION 'Snapshot conflict: Donor already has an immutable snapshot in cycle % with % shares (₹%). Cannot commit % shares.',
                          v_current_cycle, v_snap_shares, v_snap_amount, p_shares_count;
        END IF;
      END IF;

      -- Check if donor already has an immutable snapshot in next cycle or any future cycle
      SELECT commitment_id, committed_shares, expected_amount, cycle_id
      INTO v_next_snap_cid, v_next_snap_shares, v_next_snap_amount, v_last_snap_cycle
      FROM public.cycle_commitments
      WHERE donor_profile_id = p_donor_profile_id AND cycle_id >= v_next_cycle
      ORDER BY cycle_id ASC
      LIMIT 1;

      IF v_next_snap_cid IS NOT NULL THEN
        -- An upcoming cycle is already sealed with an immutable snapshot for this donor (e.g. referencing an existing SCHEDULED commitment).
        -- The new ACTIVE commitment starting at v_current_cycle MUST NOT overlap with that sealed commitment!
        -- Conclude the new ACTIVE commitment immediately before the first sealed upcoming cycle:
        v_new_end_cycle := to_char(to_date(v_last_snap_cycle || '-01', 'YYYY-MM-DD') - INTERVAL '1 month', 'YYYY-MM');

        -- For any scheduled commitments with existing snapshots: cap end_cycle_id to last snapshot cycle
        UPDATE public.commitments c
        SET end_cycle_id = sub.max_c
        FROM (
          SELECT commitment_id, max(cycle_id) AS max_c
          FROM public.cycle_commitments
          WHERE donor_profile_id = p_donor_profile_id
          GROUP BY commitment_id
        ) sub
        WHERE c.id = sub.commitment_id
          AND c.donor_profile_id = p_donor_profile_id
          AND c.status = 'SCHEDULED'
          AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

        -- Deactivate any scheduled commitments starting in or before current cycle that have NO snapshots
        UPDATE public.commitments
        SET status = 'DEACTIVATED', deactivated_at = now()
        WHERE donor_profile_id = p_donor_profile_id
          AND status = 'SCHEDULED'
          AND start_cycle_id <= v_current_cycle
          AND NOT EXISTS (
            SELECT 1 FROM public.cycle_commitments cs
            WHERE cs.commitment_id = commitments.id
          );

        -- Insert the new ACTIVE commitment spanning only up to v_new_end_cycle
        INSERT INTO public.commitments (
          donor_profile_id, shares_count, status, start_cycle_id, end_cycle_id
        ) VALUES (
          p_donor_profile_id, p_shares_count, 'ACTIVE', v_current_cycle, v_new_end_cycle
        ) RETURNING id INTO v_commitment_id;

        -- If current cycle is initialized, ensure snapshot exists
        IF EXISTS (
          SELECT 1 FROM public.campaign_cycles
          WHERE id = v_current_cycle AND initialization_status = 'INITIALIZED'
        ) THEN
          IF v_snap_cid IS NULL THEN
            INSERT INTO public.cycle_commitments (
              cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount
            ) VALUES (
              v_current_cycle, p_donor_profile_id, v_commitment_id, p_shares_count, (p_shares_count * 250.00)
            );
          END IF;
        END IF;

        -- Next cycle already has its own sealed snapshot referencing v_next_snap_cid; do NOT overwrite or insert.

      ELSE
        -- Donor has NO future snapshots sealed in cycle_commitments.
        -- Find the first genuinely uninitialized cycle after current cycle
        v_target_cycle := v_next_cycle;
        WHILE EXISTS (
          SELECT 1 FROM public.campaign_cycles
          WHERE id = v_target_cycle AND initialization_status = 'INITIALIZED'
        ) LOOP
          v_target_cycle := to_char(to_date(v_target_cycle || '-01', 'YYYY-MM-DD') + INTERVAL '1 month', 'YYYY-MM');
        END LOOP;

        IF v_target_cycle > v_next_cycle THEN
          -- Next cycle (and possibly subsequent cycles) are ALREADY INITIALIZED!
          -- Strict snapshot immutability: NEVER insert a snapshot into an already initialized cycle.
          -- The active commitment concludes at current cycle:
          v_new_end_cycle := v_current_cycle;

          -- Verify capacity in the first genuinely uninitialized cycle
          SELECT COALESCE(sum(shares_count), 0) INTO v_allocated_next
          FROM public.commitments
          WHERE status IN ('ACTIVE', 'SCHEDULED')
            AND donor_profile_id != p_donor_profile_id
            AND start_cycle_id <= v_target_cycle
            AND (end_cycle_id IS NULL OR end_cycle_id >= v_target_cycle);

          SELECT COALESCE(sum(requested_shares), 0) INTO v_reserved_next
          FROM public.waitlist
          WHERE status = 'OFFERED'
            AND donor_profile_id != p_donor_profile_id
            AND target_cycle_id = v_target_cycle
            AND invitation_expires_at > now();

          IF (v_allocated_next + v_reserved_next + p_shares_count) <= 4000 THEN
            -- Defer future commitment to the first genuinely uninitialized cycle
            INSERT INTO public.commitments (
              donor_profile_id, shares_count, status, start_cycle_id, end_cycle_id
            ) VALUES (
              p_donor_profile_id, p_shares_count, 'SCHEDULED', v_target_cycle, NULL
            );
          ELSE
            -- Capacity exhausted in first uninitialized cycle: place on waitlist for that cycle
            INSERT INTO public.waitlist (
              donor_profile_id, requested_shares, target_cycle_id, status
            ) VALUES (
              p_donor_profile_id, p_shares_count, v_target_cycle, 'WAITING'
            );
          END IF;
        ELSE
          -- Next cycle is NOT initialized yet: commitment continues ongoing
          v_new_end_cycle := NULL;
        END IF;

        -- Deactivate any previous scheduled commitments that have NO snapshots
        UPDATE public.commitments
        SET status = 'DEACTIVATED', deactivated_at = now()
        WHERE donor_profile_id = p_donor_profile_id
          AND status = 'SCHEDULED'
          AND start_cycle_id >= v_target_cycle
          AND NOT EXISTS (
            SELECT 1 FROM public.cycle_commitments cs
            WHERE cs.commitment_id = commitments.id
          );

        -- Insert the new ACTIVE commitment
        INSERT INTO public.commitments (
          donor_profile_id, shares_count, status, start_cycle_id, end_cycle_id
        ) VALUES (
          p_donor_profile_id, p_shares_count, 'ACTIVE', v_current_cycle, v_new_end_cycle
        ) RETURNING id INTO v_commitment_id;

        -- If current cycle is initialized, record snapshot if absent
        IF EXISTS (
          SELECT 1 FROM public.campaign_cycles
          WHERE id = v_current_cycle AND initialization_status = 'INITIALIZED'
        ) THEN
          IF v_snap_cid IS NULL THEN
            INSERT INTO public.cycle_commitments (
              cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount
            ) VALUES (
              v_current_cycle, p_donor_profile_id, v_commitment_id, p_shares_count, (p_shares_count * 250.00)
            );
          END IF;
        END IF;

        -- Note: Zero snapshot insertion into v_next_cycle! Next cycle snapshot is 100% immutable!

      END IF;

      RETURN jsonb_build_object('success', true, 'status', 'COMMITTED', 'commitment_id', v_commitment_id);
    ELSE
      -- Capacity exhausted: Place on Waitlist
      INSERT INTO public.waitlist (
        donor_profile_id, requested_shares, target_cycle_id, status
      ) VALUES (
        p_donor_profile_id, p_shares_count, v_current_cycle, 'WAITING'
      ) RETURNING id INTO v_waitlist_id;

      RETURN jsonb_build_object('success', true, 'status', 'WAITLISTED', 'waitlist_id', v_waitlist_id);
    END IF;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.commit_shares(uuid, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.commit_shares(uuid, int) TO authenticated;


-- RPC: Alter Commitment Shares (Delegates safely to commit_shares)
CREATE OR REPLACE FUNCTION public.alter_commitment_shares(
  p_donor_profile_id uuid,
  p_shares_count int
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  RETURN public.commit_shares(p_donor_profile_id, p_shares_count);
END;
$$;

REVOKE ALL ON FUNCTION public.alter_commitment_shares(uuid, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.alter_commitment_shares(uuid, int) TO authenticated;


-- RPC: Deactivate Commitment (Ends commitment cleanly without corrupting cycle snapshots)
CREATE OR REPLACE FUNCTION public.deactivate_commitment(
  p_commitment_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_comm public.commitments%ROWTYPE;
  v_current_cycle text;
  v_next_cycle text;
  v_conclude_at text;
  v_last_snap_cycle text;
  v_next_snap_cid uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Unauthorized'; END IF;

  -- Global mutex lock
  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Critical: Campaign settings lock row (key: main_campaign) is missing.';
  END IF;

  SELECT c.* INTO v_comm
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE c.id = p_commitment_id AND dp.account_id = auth.uid()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Commitment not found or unauthorized.';
  END IF;

  IF v_comm.status NOT IN ('ACTIVE', 'SCHEDULED') THEN
    RAISE EXCEPTION 'Commitment cannot be deactivated because its status is %.', v_comm.status;
  END IF;

  v_current_cycle := to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM');
  v_next_cycle := to_char((now() AT TIME ZONE 'Asia/Kolkata') + INTERVAL '1 month', 'YYYY-MM');

  IF v_comm.status = 'SCHEDULED' THEN
    -- Check all affected initialized cycles referencing this scheduled commitment
    SELECT max(cycle_id) INTO v_last_snap_cycle
    FROM public.cycle_commitments
    WHERE commitment_id = p_commitment_id;

    IF v_last_snap_cycle IS NOT NULL THEN
      -- The scheduled commitment is sealed in immutable snapshot(s) up to v_last_snap_cycle!
      -- It must not be immediately marked DEACTIVATED.
      IF v_comm.end_cycle_id IS NOT NULL AND v_comm.end_cycle_id <= v_last_snap_cycle THEN
        RAISE EXCEPTION 'Commitment for cycle % is sealed in an immutable snapshot through cycle % and is already scheduled to conclude at that time. It cannot be cancelled immediately. Please contact trust administration.',
                        v_comm.start_cycle_id, v_last_snap_cycle;
      ELSE
        -- Defer deactivation: conclude commitment at the end of the last sealed cycle
        UPDATE public.commitments
        SET end_cycle_id = v_last_snap_cycle
        WHERE id = p_commitment_id;

        -- For any other scheduled commitments with snapshots: cap end_cycle_id to last snapshot cycle
        UPDATE public.commitments c
        SET end_cycle_id = sub.max_c
        FROM (
          SELECT commitment_id, max(cycle_id) AS max_c
          FROM public.cycle_commitments
          WHERE donor_profile_id = v_comm.donor_profile_id
          GROUP BY commitment_id
        ) sub
        WHERE c.id = sub.commitment_id
          AND c.donor_profile_id = v_comm.donor_profile_id
          AND c.status = 'SCHEDULED'
          AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

        -- Deactivate any future scheduled commitments starting after this sealed cycle that have NO snapshots
        UPDATE public.commitments
        SET status = 'DEACTIVATED', deactivated_at = now()
        WHERE donor_profile_id = v_comm.donor_profile_id
          AND status = 'SCHEDULED'
          AND id != p_commitment_id
          AND start_cycle_id > v_last_snap_cycle
          AND NOT EXISTS (
            SELECT 1 FROM public.cycle_commitments cs
            WHERE cs.commitment_id = commitments.id
          );

        v_conclude_at := v_last_snap_cycle;

        INSERT INTO public.audit_logs (
          actor_id, action, target_type, target_id, details
        ) VALUES (
          auth.uid(), 'DEACTIVATE_COMMITMENT', 'COMMITMENT', p_commitment_id::text,
          jsonb_build_object('previous_status', v_comm.status, 'end_cycle_id', v_conclude_at, 'action', 'DEFERRED_TO_CYCLE_END')
        );

        RETURN jsonb_build_object(
          'success', true,
          'status', 'DEFERRED',
          'commitment_id', p_commitment_id,
          'end_cycle_id', v_conclude_at,
          'message', 'Commitment is sealed in cycle ' || v_conclude_at || ' snapshot and will conclude at the end of that cycle.'
        );
      END IF;
    ELSE
      -- Target cycle is NOT sealed: scheduled commitment can safely be marked DEACTIVATED immediately
      UPDATE public.commitments
      SET status = 'DEACTIVATED', deactivated_at = now()
      WHERE id = p_commitment_id;

      -- Cap any other scheduled commitments with snapshots to their max snapshotted cycle
      UPDATE public.commitments c
      SET end_cycle_id = sub.max_c
      FROM (
        SELECT commitment_id, max(cycle_id) AS max_c
        FROM public.cycle_commitments
        WHERE donor_profile_id = v_comm.donor_profile_id
        GROUP BY commitment_id
      ) sub
      WHERE c.id = sub.commitment_id
        AND c.donor_profile_id = v_comm.donor_profile_id
        AND c.status = 'SCHEDULED'
        AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

      -- Deactivate any subsequent un-snapshotted scheduled commitments
      UPDATE public.commitments
      SET status = 'DEACTIVATED', deactivated_at = now()
      WHERE donor_profile_id = v_comm.donor_profile_id
        AND status = 'SCHEDULED'
        AND id != p_commitment_id
        AND start_cycle_id >= v_comm.start_cycle_id
        AND NOT EXISTS (
          SELECT 1 FROM public.cycle_commitments cs
          WHERE cs.commitment_id = commitments.id
        );

      v_conclude_at := v_comm.start_cycle_id;
    END IF;
  ELSE
    -- Active commitment: check if next cycle has already been initialized with a snapshot for this donor
    SELECT commitment_id INTO v_next_snap_cid
    FROM public.cycle_commitments
    WHERE cycle_id = v_next_cycle AND donor_profile_id = v_comm.donor_profile_id;

    IF v_next_snap_cid IS NOT NULL THEN
      -- Next cycle snapshot is sealed.
      IF v_next_snap_cid = v_comm.id THEN
        -- Active commitment is the one snapshotted for next cycle: conclude at end of next cycle
        v_conclude_at := v_next_cycle;
        UPDATE public.commitments
        SET end_cycle_id = v_next_cycle
        WHERE id = p_commitment_id;

        -- For any other scheduled commitments with snapshots: cap their end_cycle_id to their last snapshot cycle
        UPDATE public.commitments c
        SET end_cycle_id = sub.max_c
        FROM (
          SELECT commitment_id, max(cycle_id) AS max_c
          FROM public.cycle_commitments
          WHERE donor_profile_id = v_comm.donor_profile_id
          GROUP BY commitment_id
        ) sub
        WHERE c.id = sub.commitment_id
          AND c.donor_profile_id = v_comm.donor_profile_id
          AND c.status = 'SCHEDULED'
          AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

        -- Deactivate any scheduled commitments starting after next cycle that have NO snapshots
        UPDATE public.commitments
        SET status = 'DEACTIVATED', deactivated_at = now()
        WHERE donor_profile_id = v_comm.donor_profile_id
          AND status = 'SCHEDULED'
          AND start_cycle_id > v_next_cycle
          AND NOT EXISTS (
            SELECT 1 FROM public.cycle_commitments cs
            WHERE cs.commitment_id = commitments.id
          );
      ELSE
        -- The snapshot in next cycle references a different (scheduled) commitment.
        -- Active commitment concludes at current cycle:
        v_conclude_at := v_next_cycle;
        UPDATE public.commitments
        SET end_cycle_id = v_current_cycle
        WHERE id = p_commitment_id;

        -- And that scheduled commitment must conclude at its max snapshotted cycle:
        UPDATE public.commitments c
        SET end_cycle_id = sub.max_c
        FROM (
          SELECT commitment_id, max(cycle_id) AS max_c
          FROM public.cycle_commitments
          WHERE donor_profile_id = v_comm.donor_profile_id
          GROUP BY commitment_id
        ) sub
        WHERE c.id = sub.commitment_id
          AND c.donor_profile_id = v_comm.donor_profile_id
          AND c.status = 'SCHEDULED'
          AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

        -- Deactivate any scheduled commitments starting after next cycle that have NO snapshots
        UPDATE public.commitments
        SET status = 'DEACTIVATED', deactivated_at = now()
        WHERE donor_profile_id = v_comm.donor_profile_id
          AND status = 'SCHEDULED'
          AND id != v_next_snap_cid
          AND start_cycle_id > v_next_cycle
          AND NOT EXISTS (
            SELECT 1 FROM public.cycle_commitments cs
            WHERE cs.commitment_id = commitments.id
          );
      END IF;
    ELSE
      -- Next cycle not initialized for this donor: commitment concludes at end of current cycle
      v_conclude_at := v_current_cycle;
      UPDATE public.commitments
      SET end_cycle_id = v_current_cycle
      WHERE id = p_commitment_id;

      -- Cap any scheduled commitments with snapshots
      UPDATE public.commitments c
      SET end_cycle_id = sub.max_c
      FROM (
        SELECT commitment_id, max(cycle_id) AS max_c
        FROM public.cycle_commitments
        WHERE donor_profile_id = v_comm.donor_profile_id
        GROUP BY commitment_id
      ) sub
      WHERE c.id = sub.commitment_id
        AND c.donor_profile_id = v_comm.donor_profile_id
        AND c.status = 'SCHEDULED'
        AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

      -- Deactivate any future scheduled commitment starting after current cycle that have NO snapshots
      UPDATE public.commitments
      SET status = 'DEACTIVATED', deactivated_at = now()
      WHERE donor_profile_id = v_comm.donor_profile_id
        AND status = 'SCHEDULED'
        AND start_cycle_id > v_current_cycle
        AND NOT EXISTS (
          SELECT 1 FROM public.cycle_commitments cs
          WHERE cs.commitment_id = commitments.id
        );
    END IF;
  END IF;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'DEACTIVATE_COMMITMENT', 'COMMITMENT', p_commitment_id::text,
    jsonb_build_object('previous_status', v_comm.status, 'end_cycle_id', v_conclude_at)
  );

  RETURN jsonb_build_object(
    'success', true,
    'status', CASE WHEN v_conclude_at > v_current_cycle THEN 'DEFERRED' ELSE 'CONCLUDED' END,
    'commitment_id', p_commitment_id,
    'end_cycle_id', v_conclude_at,
    'message', CASE WHEN v_conclude_at > v_current_cycle
      THEN 'Commitment is sealed through cycle ' || v_conclude_at || ' and will conclude at the end of that cycle.'
      ELSE 'Commitment concluded at the end of current cycle ' || v_current_cycle || '.'
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.deactivate_commitment(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deactivate_commitment(uuid) TO authenticated;


-- RPC: Accept Waitlist Offer
CREATE OR REPLACE FUNCTION public.accept_waitlist_offer(
  p_waitlist_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_wl public.waitlist%ROWTYPE;
  v_allocated int;
  v_other_reserved int;
  v_current_cycle text;
  v_next_cycle text;
  v_prior_cycle text;
  v_effective_cycle text;
  v_new_status text;
  v_new_commitment_id uuid;
  v_target_init_status text;
  v_target_is_active boolean;
  v_snap_cid uuid;
  v_snap_shares int;
BEGIN
  -- Global mutex lock: Ensure row exists and is locked FOR UPDATE
  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Critical: Campaign settings lock row (key: main_campaign) is missing. Cannot acquire capacity lock.';
  END IF;

  SELECT * INTO v_wl FROM public.waitlist WHERE id = p_waitlist_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Waitlist record not found.'; END IF;

  -- Caller ownership and profile active check
  IF NOT EXISTS (
    SELECT 1 FROM public.donor_profiles
    WHERE id = v_wl.donor_profile_id AND account_id = auth.uid() AND is_active = true
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Invalid, inactive, or unowned donor profile for this reservation.';
  END IF;

  IF v_wl.status != 'OFFERED' THEN
    RAISE EXCEPTION 'This waitlist offer is no longer valid (status: %).', v_wl.status;
  END IF;

  -- Reject NULL or expired invitation timestamps
  IF v_wl.invitation_expires_at IS NULL OR now() > v_wl.invitation_expires_at THEN
    RAISE EXCEPTION 'This waitlist offer is invalid or has expired. Please contact the trust for a new offer.';
  END IF;

  v_current_cycle := to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM');
  v_next_cycle := to_char((now() AT TIME ZONE 'Asia/Kolkata') + INTERVAL '1 month', 'YYYY-MM');

  -- Inspect target cycle initialization and active status
  SELECT initialization_status, is_active INTO v_target_init_status, v_target_is_active
  FROM public.campaign_cycles
  WHERE id = v_wl.target_cycle_id;

  IF NOT FOUND THEN
    v_target_init_status := 'PENDING_INITIALIZATION';
    v_target_is_active := false;
  END IF;

  -- =========================================================================
  -- STATE 1: Target cycle is INITIALIZED AND ACTIVE
  -- The active cycle's monthly commitment snapshots are already sealed.
  -- Offers cannot replace or alter commitments for an active sealed cycle.
  -- The offer remains in OFFERED status (recoverable).
  -- =========================================================================
  IF v_target_init_status = 'INITIALIZED' AND v_target_is_active = true THEN
    RAISE EXCEPTION 'Cannot accept waitlist offer for cycle %: Cycle is active and its monthly commitment snapshot is sealed. Offers cannot replace commitments in an active sealed cycle. The offer remains in its offered state and can be rescheduled for the next cycle by trust administration.',
                    v_wl.target_cycle_id;
  END IF;

  -- =========================================================================
  -- STATE 2: Target cycle is INITIALIZED BUT INACTIVE
  -- Upcoming cycle that was prepared in advance with sealed snapshots.
  -- Policy: Snapshot immutability requires that an already initialized cycle
  -- is NEVER modified (no snapshot insertion, update, or deletion).
  -- Whether the donor has an existing snapshot or no snapshot in target_cycle_id,
  -- preserve the initialized cycle unchanged and defer the new commitment
  -- to the first genuinely uninitialized cycle after target_cycle_id.
  -- =========================================================================
  IF v_target_init_status = 'INITIALIZED' AND v_target_is_active = false THEN
    -- Check if donor already has a sealed snapshot in this initialized cycle (for audit logging)
    SELECT commitment_id, committed_shares INTO v_snap_cid, v_snap_shares
    FROM public.cycle_commitments
    WHERE cycle_id = v_wl.target_cycle_id AND donor_profile_id = v_wl.donor_profile_id;

    -- Determine the first genuinely uninitialized cycle after target_cycle_id
    v_effective_cycle := to_char(to_date(v_wl.target_cycle_id || '-01', 'YYYY-MM-DD') + INTERVAL '1 month', 'YYYY-MM');

    WHILE EXISTS (
      SELECT 1 FROM public.campaign_cycles
      WHERE id = v_effective_cycle AND initialization_status = 'INITIALIZED'
    ) LOOP
      v_effective_cycle := to_char(to_date(v_effective_cycle || '-01', 'YYYY-MM-DD') + INTERVAL '1 month', 'YYYY-MM');
    END LOOP;

    -- Prior cycle immediately preceding the effective uninitialized cycle
    v_prior_cycle := to_char(to_date(v_effective_cycle || '-01', 'YYYY-MM-DD') - INTERVAL '1 month', 'YYYY-MM');

    -- Verify capacity in the effective cycle (excluding this donor's commitments and reservations to avoid double counting)
    SELECT COALESCE(sum(shares_count), 0) INTO v_allocated
    FROM public.commitments
    WHERE status IN ('ACTIVE', 'SCHEDULED')
      AND donor_profile_id != v_wl.donor_profile_id
      AND start_cycle_id <= v_effective_cycle
      AND (end_cycle_id IS NULL OR end_cycle_id >= v_effective_cycle);

    SELECT COALESCE(sum(requested_shares), 0) INTO v_other_reserved
    FROM public.waitlist
    WHERE status = 'OFFERED'
      AND id != p_waitlist_id
      AND donor_profile_id != v_wl.donor_profile_id
      AND target_cycle_id = v_effective_cycle
      AND invitation_expires_at > now();

    IF (v_allocated + v_other_reserved + v_wl.requested_shares) > 4000 THEN
      RAISE EXCEPTION 'Cannot accept waitlist offer: Target cycle % is already initialized/sealed. Deferral to upcoming uninitialized cycle % failed due to insufficient capacity (allocated: %, reserved: %, requested: %, capacity: 4000). The offer remains in OFFERED status. Please contact trust administration.',
                      v_wl.target_cycle_id, v_effective_cycle, v_allocated, v_other_reserved, v_wl.requested_shares;
    END IF;

    -- Conclude any existing ACTIVE commitment of this donor at v_prior_cycle
    UPDATE public.commitments
    SET end_cycle_id = v_prior_cycle
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'ACTIVE'
      AND (end_cycle_id IS NULL OR end_cycle_id > v_prior_cycle);

    -- If donor has snapshotted commitment(s), cap their end_cycle_id to their last snapshot cycle
    UPDATE public.commitments c
    SET end_cycle_id = sub.max_c
    FROM (
      SELECT commitment_id, max(cycle_id) AS max_c
      FROM public.cycle_commitments
      WHERE donor_profile_id = v_wl.donor_profile_id
      GROUP BY commitment_id
    ) sub
    WHERE c.id = sub.commitment_id
      AND c.donor_profile_id = v_wl.donor_profile_id
      AND c.status = 'SCHEDULED'
      AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

    -- For un-snapshotted scheduled commitments starting before v_effective_cycle: conclude at v_prior_cycle
    UPDATE public.commitments
    SET end_cycle_id = v_prior_cycle
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'SCHEDULED'
      AND start_cycle_id < v_effective_cycle
      AND (end_cycle_id IS NULL OR end_cycle_id > v_prior_cycle)
      AND NOT EXISTS (
        SELECT 1 FROM public.cycle_commitments cs
        WHERE cs.commitment_id = commitments.id
      );

    -- Deactivate any scheduled commitments starting at or after v_effective_cycle that have NO snapshots
    UPDATE public.commitments
    SET status = 'DEACTIVATED', deactivated_at = now()
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'SCHEDULED'
      AND start_cycle_id >= v_effective_cycle
      AND NOT EXISTS (
        SELECT 1 FROM public.cycle_commitments cs
        WHERE cs.commitment_id = commitments.id
      );

    -- Insert deferred SCHEDULED commitment starting at the uninitialized effective cycle
    INSERT INTO public.commitments (
      donor_profile_id, shares_count, status, start_cycle_id, end_cycle_id
    ) VALUES (
      v_wl.donor_profile_id, v_wl.requested_shares, 'SCHEDULED', v_effective_cycle, NULL
    ) RETURNING id INTO v_new_commitment_id;

    UPDATE public.waitlist SET status = 'ACCEPTED', updated_at = now() WHERE id = p_waitlist_id;

    INSERT INTO public.audit_logs (
      actor_id, action, target_type, target_id, details
    ) VALUES (
      auth.uid(), 'ACCEPT_WAITLIST_OFFER_DEFERRED', 'WAITLIST', p_waitlist_id::text,
      jsonb_build_object(
        'target_cycle_id', v_wl.target_cycle_id,
        'effective_cycle', v_effective_cycle,
        'shares', v_wl.requested_shares,
        'commitment_id', v_new_commitment_id,
        'deferral_reason', 'Target cycle ' || v_wl.target_cycle_id || ' is already initialized/sealed. Deferring to first uninitialized cycle ' || v_effective_cycle || ' to preserve snapshot immutability.',
        'had_target_cycle_snapshot', (v_snap_cid IS NOT NULL),
        'prior_sealed_shares', v_snap_shares
      )
    );

    RETURN jsonb_build_object(
      'success', true,
      'status', 'DEFERRED',
      'commitment_id', v_new_commitment_id,
      'target_cycle_id', v_wl.target_cycle_id,
      'effective_cycle', v_effective_cycle,
      'shares', v_wl.requested_shares,
      'message', 'Target cycle ' || v_wl.target_cycle_id || ' is sealed. Offer accepted and deferred to first uninitialized cycle ' || v_effective_cycle || '.'
    );
  END IF;

  -- =========================================================================
  -- STATE 3: Target cycle is NOT INITIALIZED
  -- Standard flow: capacity check and commitment creation without snapshot conflicts.
  -- =========================================================================
  SELECT COALESCE(sum(shares_count), 0) INTO v_allocated
  FROM public.commitments
  WHERE status IN ('ACTIVE', 'SCHEDULED')
    AND donor_profile_id != v_wl.donor_profile_id
    AND start_cycle_id <= v_wl.target_cycle_id
    AND (end_cycle_id IS NULL OR end_cycle_id >= v_wl.target_cycle_id);

  SELECT COALESCE(sum(requested_shares), 0) INTO v_other_reserved
  FROM public.waitlist
  WHERE status = 'OFFERED'
    AND id != p_waitlist_id
    AND donor_profile_id != v_wl.donor_profile_id
    AND target_cycle_id = v_wl.target_cycle_id
    AND invitation_expires_at > now();

  IF (v_allocated + v_other_reserved + v_wl.requested_shares) > 4000 THEN
    RAISE EXCEPTION 'Insufficient capacity in cycle % to fulfill this reservation.', v_wl.target_cycle_id;
  END IF;

  IF v_wl.target_cycle_id > v_current_cycle THEN
    v_new_status := 'SCHEDULED';
    v_prior_cycle := to_char(to_date(v_wl.target_cycle_id || '-01', 'YYYY-MM-DD') - INTERVAL '1 month', 'YYYY-MM');

    UPDATE public.commitments
    SET end_cycle_id = v_prior_cycle
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'ACTIVE'
      AND (end_cycle_id IS NULL OR end_cycle_id > v_prior_cycle);

    -- Cap any scheduled commitments with snapshots to their max snapshotted cycle
    UPDATE public.commitments c
    SET end_cycle_id = sub.max_c
    FROM (
      SELECT commitment_id, max(cycle_id) AS max_c
      FROM public.cycle_commitments
      WHERE donor_profile_id = v_wl.donor_profile_id
      GROUP BY commitment_id
    ) sub
    WHERE c.id = sub.commitment_id
      AND c.status = 'SCHEDULED'
      AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

    -- For un-snapshotted scheduled commitments starting before target cycle: conclude at v_prior_cycle
    UPDATE public.commitments
    SET end_cycle_id = v_prior_cycle
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'SCHEDULED'
      AND start_cycle_id < v_wl.target_cycle_id
      AND (end_cycle_id IS NULL OR end_cycle_id > v_prior_cycle)
      AND NOT EXISTS (
        SELECT 1 FROM public.cycle_commitments cs
        WHERE cs.commitment_id = commitments.id
      );

    -- Deactivate any scheduled commitments starting at or after target cycle that have NO snapshots
    UPDATE public.commitments
    SET status = 'DEACTIVATED', deactivated_at = now()
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'SCHEDULED'
      AND start_cycle_id >= v_wl.target_cycle_id
      AND NOT EXISTS (
        SELECT 1 FROM public.cycle_commitments cs
        WHERE cs.commitment_id = commitments.id
      );
  ELSE
    v_new_status := 'ACTIVE';

    UPDATE public.commitments
    SET status = 'SUPERSEDED', end_cycle_id = v_current_cycle, deactivated_at = now()
    WHERE donor_profile_id = v_wl.donor_profile_id AND status = 'ACTIVE';

    -- Cap any scheduled commitments with snapshots to their max snapshotted cycle
    UPDATE public.commitments c
    SET end_cycle_id = sub.max_c
    FROM (
      SELECT commitment_id, max(cycle_id) AS max_c
      FROM public.cycle_commitments
      WHERE donor_profile_id = v_wl.donor_profile_id
      GROUP BY commitment_id
    ) sub
    WHERE c.id = sub.commitment_id
      AND c.status = 'SCHEDULED'
      AND (c.end_cycle_id IS NULL OR c.end_cycle_id > sub.max_c);

    -- Deactivate any scheduled commitments that have NO snapshots
    UPDATE public.commitments
    SET status = 'DEACTIVATED', deactivated_at = now()
    WHERE donor_profile_id = v_wl.donor_profile_id
      AND status = 'SCHEDULED'
      AND NOT EXISTS (
        SELECT 1 FROM public.cycle_commitments cs
        WHERE cs.commitment_id = commitments.id
      );
  END IF;

  INSERT INTO public.commitments (
    donor_profile_id, shares_count, status, start_cycle_id, end_cycle_id
  ) VALUES (
    v_wl.donor_profile_id, v_wl.requested_shares, v_new_status, v_wl.target_cycle_id, NULL
  ) RETURNING id INTO v_new_commitment_id;

  UPDATE public.waitlist SET status = 'ACCEPTED', updated_at = now() WHERE id = p_waitlist_id;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'ACCEPT_WAITLIST_OFFER', 'WAITLIST', p_waitlist_id::text,
    jsonb_build_object('target_cycle_id', v_wl.target_cycle_id, 'shares', v_wl.requested_shares, 'commitment_id', v_new_commitment_id, 'cycle_state', 'NOT_INITIALIZED')
  );

  RETURN jsonb_build_object('success', true, 'commitment_id', v_new_commitment_id, 'status', v_new_status);
END;
$$;

REVOKE ALL ON FUNCTION public.accept_waitlist_offer(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.accept_waitlist_offer(uuid) TO authenticated;



-- RPC: Submit Recurring Payment Claim
CREATE OR REPLACE FUNCTION public.submit_payment_claim(
  p_donor_profile_id uuid,
  p_cycle_id text,
  p_payment_method text,
  p_reference_no text,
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
  v_expected_shares int;
  v_expected_amount numeric(12,2);
  v_claim_id uuid;
  v_canonical_ref text;
  v_clean_raw_ref text;
BEGIN
  -- 1. Explicit argument validation
  IF p_donor_profile_id IS NULL THEN
    RAISE EXCEPTION 'Donor profile ID is required.';
  END IF;

  IF p_cycle_id IS NULL OR trim(p_cycle_id) = '' THEN
    RAISE EXCEPTION 'Cycle ID is required.';
  END IF;

  IF p_payment_method IS NULL OR p_payment_method NOT IN ('UPI', 'BANK_TRANSFER') THEN
    RAISE EXCEPTION 'Payment method is required and must be UPI or BANK_TRANSFER.';
  END IF;

  -- 2. Caller profile ownership verification
  IF NOT EXISTS (
    SELECT 1 FROM public.donor_profiles
    WHERE id = p_donor_profile_id AND account_id = auth.uid() AND is_active = true
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Invalid, inactive, or unowned donor profile.';
  END IF;

  -- 3. Verify cycle is initialized and accepting payments
  IF NOT EXISTS (
    SELECT 1 FROM public.campaign_cycles
    WHERE id = p_cycle_id AND is_active = true AND initialization_status = 'INITIALIZED'
  ) THEN
    RAISE EXCEPTION 'Cycle % is not active or initialized for payments.', p_cycle_id;
  END IF;

  -- 4. Authoritative Snapshot Lookup & Row Lock for Concurrency Serialization
  SELECT commitment_id, committed_shares, expected_amount
  INTO v_commitment_id, v_expected_shares, v_expected_amount
  FROM public.cycle_commitments
  WHERE cycle_id = p_cycle_id AND donor_profile_id = p_donor_profile_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active commitment snapshot found for donor profile % in cycle %.', p_donor_profile_id, p_cycle_id;
  END IF;

  -- 5. Check for existing PENDING or VERIFIED claim
  IF EXISTS (
    SELECT 1 FROM public.payment_claims
    WHERE donor_profile_id = p_donor_profile_id
      AND cycle_id = p_cycle_id
      AND status IN ('PENDING', 'VERIFIED')
  ) THEN
    RAISE EXCEPTION 'An active (PENDING) or verified payment claim already exists for this cycle.';
  END IF;

  -- Validate raw and canonical transaction reference
  IF p_reference_no IS NULL OR trim(p_reference_no) = '' THEN
    RAISE EXCEPTION 'Transaction reference number is required and cannot be empty.';
  END IF;

  v_clean_raw_ref := trim(p_reference_no);
  IF char_length(v_clean_raw_ref) < 4 THEN
    RAISE EXCEPTION 'Transaction reference number must be at least 4 characters.';
  END IF;

  IF char_length(v_clean_raw_ref) > 100 THEN
    RAISE EXCEPTION 'Transaction reference number exceeds maximum permitted length (100 characters).';
  END IF;

  -- Canonical comparison reference (whitespace-stripped, uppercase for case-insensitive banking systems)
  v_canonical_ref := public.normalize_payment_reference(v_clean_raw_ref);
  IF char_length(v_canonical_ref) < 4 THEN
    RAISE EXCEPTION 'Canonical transaction reference is invalid or too short.';
  END IF;

  -- 5. Atomic Reference Registry Locking (Enforces uniqueness globally across payment methods)
  v_claim_id := gen_random_uuid();

  INSERT INTO public.transaction_reference_registry (
    source_type, source_id, payment_method, reference_no, canonical_reference, status
  ) VALUES (
    'RECURRING_CLAIM', v_claim_id, p_payment_method, v_clean_raw_ref, v_canonical_ref, 'LOCKED'
  );

  -- 6. Insert Payment Claim with Server-Authoritative Amount and preserved raw reference
  INSERT INTO public.payment_claims (
    id, donor_profile_id, cycle_id, commitment_id,
    claimed_amount, shares_covered, payment_method,
    reference_no, receipt_url, notes, status
  ) VALUES (
    v_claim_id, p_donor_profile_id, p_cycle_id, v_commitment_id,
    v_expected_amount, v_expected_shares, p_payment_method,
    v_clean_raw_ref, p_receipt_url, p_notes, 'PENDING'
  );

  RETURN jsonb_build_object(
    'success', true,
    'claim_id', v_claim_id,
    'amount', v_expected_amount,
    'shares', v_expected_shares
  );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_payment_claim(uuid, text, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_payment_claim(uuid, text, text, text, text, text) TO authenticated;


-- RPC: Submit Guest Donation (Public/Anonymous with Abuse Prevention & Rate Limiting)
CREATE OR REPLACE FUNCTION public.submit_guest_donation(
  p_donor_name text,
  p_phone_number text,
  p_email text,
  p_amount numeric,
  p_payment_method text,
  p_reference_no text,
  p_receipt_url text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_donation_id uuid;
  v_canonical_ref text;
  v_clean_raw_ref text;
  v_client_ip text;
  v_window_start timestamptz;
  v_rate_limit_count int;
BEGIN
  -- 1. Extract and sanitize client IP (cf-connecting-ip -> x-real-ip -> x-forwarded-for)
  -- NOTE: This database-level rate limiting is a secondary safeguard and defense-in-depth measure only.
  -- Client HTTP headers passed via PostgREST are NOT a trusted production identity boundary.
  -- Production guest donation submissions strictly require a server-side Edge Function with trusted IP
  -- extraction and Cloudflare Turnstile CAPTCHA verification; this Edge Function has not yet been implemented
  -- and must be deployed prior to exposing the public donation form to live traffic.
  BEGIN
    v_client_ip := split_part(COALESCE(
      current_setting('request.headers', true)::json->>'cf-connecting-ip',
      current_setting('request.headers', true)::json->>'x-real-ip',
      current_setting('request.headers', true)::json->>'x-forwarded-for',
      '127.0.0.1'
    ), ',', 1);
    v_client_ip := trim(v_client_ip);
    PERFORM v_client_ip::inet;
  EXCEPTION WHEN OTHERS THEN
    v_client_ip := '127.0.0.1';
  END;

  -- 2. Input validation (Validated before rate-limit consumption so client formatting errors do not exhaust quota)
  IF p_donor_name IS NULL OR char_length(trim(p_donor_name)) < 2 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_NAME', 'message', 'Donor name is required and must be at least 2 characters.');
  END IF;

  IF char_length(trim(p_donor_name)) > 200 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_NAME', 'message', 'Donor name exceeds maximum permitted length (200 characters).');
  END IF;

  IF p_phone_number IS NULL OR char_length(trim(p_phone_number)) > 20 OR p_phone_number !~ '^\+?[0-9]{10,15}$' THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_PHONE', 'message', 'Invalid phone number format. Must be 10 to 15 digits with optional leading +.');
  END IF;

  IF p_email IS NOT NULL AND trim(p_email) != '' THEN
    IF char_length(trim(p_email)) > 255 OR trim(p_email) !~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' THEN
      RETURN jsonb_build_object('success', false, 'error', 'INVALID_EMAIL', 'message', 'Invalid email address format.');
    END IF;
  END IF;

  IF p_amount IS NULL OR p_amount < 10.00 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_AMOUNT', 'message', 'Minimum guest donation amount is ₹10.00.');
  END IF;

  IF p_amount > 500000.00 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_AMOUNT', 'message', 'Maximum single guest donation amount is ₹5,00,000.00.');
  END IF;

  IF round(p_amount, 2) != p_amount THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_AMOUNT', 'message', 'Donation amount cannot have fractional paise.');
  END IF;

  IF p_payment_method IS NULL OR p_payment_method NOT IN ('UPI', 'BANK_TRANSFER') THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_METHOD', 'message', 'Payment method is required and must be UPI or BANK_TRANSFER.');
  END IF;

  IF p_reference_no IS NULL OR trim(p_reference_no) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_REFERENCE', 'message', 'Transaction reference number is required and cannot be empty.');
  END IF;

  v_clean_raw_ref := trim(p_reference_no);
  IF char_length(v_clean_raw_ref) < 4 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_REFERENCE', 'message', 'Transaction reference number must be at least 4 characters.');
  END IF;

  IF char_length(v_clean_raw_ref) > 100 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_REFERENCE', 'message', 'Transaction reference number exceeds maximum permitted length (100 characters).');
  END IF;

  IF p_notes IS NOT NULL AND char_length(trim(p_notes)) > 1000 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_NOTES', 'message', 'Notes exceed maximum permitted length (1000 characters).');
  END IF;

  IF p_receipt_url IS NOT NULL AND char_length(trim(p_receipt_url)) > 500 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_RECEIPT_URL', 'message', 'Receipt URL exceeds maximum permitted length (500 characters).');
  END IF;

  v_canonical_ref := public.normalize_payment_reference(v_clean_raw_ref);
  IF char_length(v_canonical_ref) < 4 THEN
    RETURN jsonb_build_object('success', false, 'error', 'INVALID_REFERENCE', 'message', 'Canonical transaction reference is invalid or too short.');
  END IF;

  -- 3. Rate limiting (Only valid format submissions consume rate limit quota: 5 submissions per IP per 10-minute window)
  v_window_start := date_trunc('hour', now()) + (floor(extract(minute FROM now()) / 10) * 10 || ' minutes')::interval;

  INSERT INTO public.guest_donation_rate_limits (ip_address, window_start, request_count)
  VALUES (v_client_ip, v_window_start, 1)
  ON CONFLICT (ip_address, window_start)
  DO UPDATE SET request_count = guest_donation_rate_limits.request_count + 1
  RETURNING request_count INTO v_rate_limit_count;

  IF v_rate_limit_count > 5 THEN
    RETURN jsonb_build_object(
      'success', false,
      'error', 'RATE_LIMIT_EXCEEDED',
      'message', 'Too many donation submissions from this network. Please wait 10 minutes before trying again.'
    );
  END IF;

  v_donation_id := gen_random_uuid();

  -- 4. Check for duplicate reference in registry (cross-method atomic duplicate prevention)
  BEGIN
    INSERT INTO public.transaction_reference_registry (
      source_type, source_id, payment_method, reference_no, canonical_reference, status
    ) VALUES (
      'GUEST_DONATION', v_donation_id, p_payment_method, v_clean_raw_ref, v_canonical_ref, 'LOCKED'
    );
  EXCEPTION
    WHEN unique_violation THEN
      RETURN jsonb_build_object(
        'success', false,
        'error', 'DUPLICATE_REFERENCE',
        'message', 'This transaction reference number has already been submitted or claimed.'
      );
  END;

  -- 5. Public guest donations enter as unverified reports (REPORTED) with raw reference preserved
  INSERT INTO public.guest_donations (
    id, donor_name, phone_number, email, amount,
    payment_method, reference_no, receipt_url, notes, status
  ) VALUES (
    v_donation_id, trim(p_donor_name), trim(p_phone_number), trim(COALESCE(p_email, '')),
    p_amount, p_payment_method, v_clean_raw_ref, p_receipt_url, p_notes, 'REPORTED'
  );

  RETURN jsonb_build_object('success', true, 'donation_id', v_donation_id);
END;
$$;

REVOKE ALL ON FUNCTION public.submit_guest_donation(text, text, text, numeric, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_guest_donation(text, text, text, numeric, text, text, text, text) TO anon, authenticated;


-- ==============================================================================
-- SECTION 3: ADMINISTRATIVE RPC FUNCTIONS
-- ==============================================================================

-- RPC: Verify Payment Claim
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

REVOKE ALL ON FUNCTION public.verify_payment_claim(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_payment_claim(uuid, text) TO authenticated, service_role;


-- RPC: Reject Payment Claim
CREATE OR REPLACE FUNCTION public.reject_payment_claim(
  p_claim_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_claim public.payment_claims%ROWTYPE;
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

  IF p_reason IS NULL OR trim(p_reason) = '' OR char_length(trim(p_reason)) < 5 THEN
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
  SET status = 'REJECTED', notes = COALESCE(notes || E'\nRejection: ' || trim(p_reason), trim(p_reason)), updated_at = now()
  WHERE id = p_claim_id;

  -- Release reference in registry so donor may resubmit
  UPDATE public.transaction_reference_registry
  SET status = 'RELEASED', updated_at = now()
  WHERE source_id = p_claim_id;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'REJECT_PAYMENT_CLAIM', 'PAYMENT_CLAIM', p_claim_id::text,
    jsonb_build_object(
      'reason', trim(p_reason),
      'actor_role', COALESCE(auth.role(), 'service_role')
    )
  );

  RETURN jsonb_build_object('success', true, 'claim_id', p_claim_id);
END;
$$;

REVOKE ALL ON FUNCTION public.reject_payment_claim(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_payment_claim(uuid, text) TO authenticated, service_role;


-- RPC: Reverse Verified Payment
CREATE OR REPLACE FUNCTION public.reverse_verified_payment(
  p_verified_payment_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_vp public.verified_payments%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  IF p_verified_payment_id IS NULL THEN
    RAISE EXCEPTION 'Verified payment ID is required.';
  END IF;

  IF p_reason IS NULL OR trim(p_reason) = '' OR char_length(trim(p_reason)) < 5 THEN
    RAISE EXCEPTION 'Reversal reason is required and must be at least 5 characters.';
  END IF;

  IF char_length(trim(p_reason)) > 1000 THEN
    RAISE EXCEPTION 'Reversal reason exceeds maximum permitted length (1000 characters).';
  END IF;

  SELECT * INTO v_vp FROM public.verified_payments WHERE id = p_verified_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Verified payment not found.'; END IF;

  IF v_vp.status = 'REVERSED' THEN
    RAISE EXCEPTION 'This payment has already been reversed.';
  END IF;

  -- 1. Mark verified payment REVERSED
  UPDATE public.verified_payments
  SET status = 'REVERSED'
  WHERE id = p_verified_payment_id;

  -- 2. Mark original claim REVERSED
  UPDATE public.payment_claims
  SET status = 'REVERSED', updated_at = now()
  WHERE id = v_vp.claim_id;

  -- 3. Permanently revoke transaction reference (fraud/chargeback protection)
  UPDATE public.transaction_reference_registry
  SET status = 'PERMANENTLY_REVOKED', updated_at = now()
  WHERE source_id = v_vp.claim_id;

  -- 4. Record immutable reversal entry
  INSERT INTO public.payment_reversals (
    verified_payment_id, reversed_by, reason, reversed_at
  ) VALUES (
    p_verified_payment_id, auth.uid(), trim(p_reason), now()
  ) RETURNING id INTO v_reversal_id;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'REVERSE_VERIFIED_PAYMENT', 'VERIFIED_PAYMENT', p_verified_payment_id::text,
    jsonb_build_object(
      'reversal_id', v_reversal_id,
      'reason', trim(p_reason),
      'actor_role', COALESCE(auth.role(), 'service_role')
    )
  );

  RETURN jsonb_build_object('success', true, 'reversal_id', v_reversal_id);
END;
$$;

REVOKE ALL ON FUNCTION public.reverse_verified_payment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reverse_verified_payment(uuid, text) TO authenticated, service_role;


-- RPC: Verify Guest Donation (Admin Only)
CREATE OR REPLACE FUNCTION public.verify_guest_donation(
  p_donation_id uuid,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_donation public.guest_donations%ROWTYPE;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  IF p_donation_id IS NULL THEN
    RAISE EXCEPTION 'Donation ID is required.';
  END IF;

  SELECT * INTO v_donation FROM public.guest_donations WHERE id = p_donation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Guest donation not found.'; END IF;

  IF v_donation.status != 'REPORTED' THEN
    RAISE EXCEPTION 'Guest donation cannot be verified because status is %.', v_donation.status;
  END IF;

  UPDATE public.guest_donations
  SET status = 'VERIFIED',
      verified_at = now(),
      verified_by = auth.uid(),
      notes = CASE WHEN p_notes IS NOT NULL THEN COALESCE(notes || E'\n', '') || trim(p_notes) ELSE notes END
  WHERE id = p_donation_id;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'VERIFY_GUEST_DONATION', 'GUEST_DONATION', p_donation_id::text,
    jsonb_build_object(
      'amount', v_donation.amount,
      'donor_name', v_donation.donor_name,
      'actor_role', COALESCE(auth.role(), 'service_role')
    )
  );

  RETURN jsonb_build_object('success', true, 'donation_id', p_donation_id);
END;
$$;

REVOKE ALL ON FUNCTION public.verify_guest_donation(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_guest_donation(uuid, text) TO authenticated, service_role;


-- RPC: Reject Guest Donation (Admin Only)
CREATE OR REPLACE FUNCTION public.reject_guest_donation(
  p_donation_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_donation public.guest_donations%ROWTYPE;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  IF p_donation_id IS NULL THEN
    RAISE EXCEPTION 'Donation ID is required.';
  END IF;

  IF p_reason IS NULL OR trim(p_reason) = '' OR char_length(trim(p_reason)) < 5 THEN
    RAISE EXCEPTION 'Rejection reason is required and must be at least 5 characters.';
  END IF;

  IF char_length(trim(p_reason)) > 1000 THEN
    RAISE EXCEPTION 'Rejection reason exceeds maximum permitted length (1000 characters).';
  END IF;

  SELECT * INTO v_donation FROM public.guest_donations WHERE id = p_donation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Guest donation not found.'; END IF;

  IF v_donation.status != 'REPORTED' THEN
    RAISE EXCEPTION 'Guest donation cannot be rejected because status is %.', v_donation.status;
  END IF;

  UPDATE public.guest_donations
  SET status = 'REJECTED',
      notes = COALESCE(notes || E'\nRejection: ' || trim(p_reason), trim(p_reason))
  WHERE id = p_donation_id;

  -- Release reference in registry so donor may resubmit if entered erroneously
  UPDATE public.transaction_reference_registry
  SET status = 'RELEASED', updated_at = now()
  WHERE source_id = p_donation_id;

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'REJECT_GUEST_DONATION', 'GUEST_DONATION', p_donation_id::text,
    jsonb_build_object(
      'reason', trim(p_reason),
      'actor_role', COALESCE(auth.role(), 'service_role')
    )
  );

  RETURN jsonb_build_object('success', true, 'donation_id', p_donation_id);
END;
$$;

REVOKE ALL ON FUNCTION public.reject_guest_donation(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_guest_donation(uuid, text) TO authenticated, service_role;


-- RPC: Request Profile Link (Donor claims an existing or unclaimed profile)
-- Employs blind check to prevent arbitrary donor profile UUID enumeration
CREATE OR REPLACE FUNCTION public.request_profile_link(
  p_donor_profile_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_existing_account_id uuid;
  v_is_active boolean;
  v_pending_count int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  -- Transaction-level advisory lock serializes simultaneous requests per caller account
  PERFORM pg_advisory_xact_lock(hashtext('profile_link_account_' || auth.uid()::text));

  IF p_donor_profile_id IS NULL THEN
    RAISE EXCEPTION 'Donor profile ID is required.';
  END IF;

  -- Per-account request throttling: Limit to at most 3 active PENDING link requests per user account
  SELECT count(*) INTO v_pending_count
  FROM public.profile_link_requests
  WHERE requester_account_id = auth.uid() AND status = 'PENDING';

  IF v_pending_count >= 3 THEN
    -- Return uniform response without creating request to throttle request spam
    RETURN jsonb_build_object(
      'success', true,
      'message', 'If the profile exists and is eligible for linking, your request has been submitted for review.'
    );
  END IF;

  -- Blind check: Lookup profile without throwing descriptive errors to caller
  SELECT account_id, is_active INTO v_existing_account_id, v_is_active
  FROM public.donor_profiles
  WHERE id = p_donor_profile_id;

  -- Only record request if profile genuinely exists, is active, has no existing owner
  IF FOUND AND v_is_active = true AND v_existing_account_id IS NULL THEN
    BEGIN
      INSERT INTO public.profile_link_requests (
        id, requester_account_id, donor_profile_id, status
      ) VALUES (
        gen_random_uuid(), auth.uid(), p_donor_profile_id, 'PENDING'
      );
    EXCEPTION
      WHEN unique_violation THEN
        -- A concurrent request or existing pending link request already exists for this profile;
        -- absorb the exception silently to guarantee blind response and prevent leaking existence.
        NULL;
    END;
  END IF;

  -- Always return uniform generic response regardless of existence or outcome to prevent UUID enumeration
  RETURN jsonb_build_object(
    'success', true,
    'message', 'If the profile exists and is eligible for linking, your request has been submitted for review.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.request_profile_link(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.request_profile_link(uuid) TO authenticated;


-- RPC: Approve Profile Link (Admin links unowned profile to requesting account)
CREATE OR REPLACE FUNCTION public.approve_profile_link(
  p_request_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_req public.profile_link_requests%ROWTYPE;
  v_dp public.donor_profiles%ROWTYPE;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  SELECT * INTO v_req FROM public.profile_link_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile link request not found.'; END IF;

  IF v_req.status != 'PENDING' THEN
    RAISE EXCEPTION 'Request cannot be approved because status is %.', v_req.status;
  END IF;

  -- Row lock target donor profile and verify it remains unowned
  SELECT * INTO v_dp FROM public.donor_profiles WHERE id = v_req.donor_profile_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target donor profile not found.';
  END IF;

  IF v_dp.account_id IS NOT NULL THEN
    RAISE EXCEPTION 'Cannot approve link: Donor profile % is already owned by account %.',
                    v_dp.id, v_dp.account_id;
  END IF;

  -- Link profile to requester account
  UPDATE public.donor_profiles
  SET account_id = v_req.requester_account_id, updated_at = now()
  WHERE id = v_req.donor_profile_id;

  -- Mark current request approved
  UPDATE public.profile_link_requests
  SET status = 'APPROVED', reviewed_by = auth.uid(), reviewed_at = now()
  WHERE id = p_request_id;

  -- Automatically reject any other pending requests for the same profile
  UPDATE public.profile_link_requests
  SET status = 'REJECTED', reviewed_by = auth.uid(), reviewed_at = now()
  WHERE donor_profile_id = v_req.donor_profile_id
    AND id != p_request_id
    AND status = 'PENDING';

  INSERT INTO public.audit_logs (
    actor_id, action, target_type, target_id, details
  ) VALUES (
    auth.uid(), 'APPROVE_PROFILE_LINK', 'PROFILE_LINK_REQUEST', p_request_id::text,
    jsonb_build_object('donor_profile_id', v_req.donor_profile_id, 'requester_account_id', v_req.requester_account_id)
  );

  RETURN jsonb_build_object('success', true, 'donor_profile_id', v_req.donor_profile_id);
END;
$$;

REVOKE ALL ON FUNCTION public.approve_profile_link(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_profile_link(uuid) TO authenticated, service_role;


-- ==============================================================================
-- SECTION 4: CYCLE INITIALIZATION & MAINTENANCE FUNCTIONS
-- ==============================================================================

-- RPC: Initialize Cycle Commitments (Automatic / Scheduled / Admin)
CREATE OR REPLACE FUNCTION public.initialize_cycle_commitments(
  p_cycle_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now_ist timestamp;
  v_current_cycle text;
  v_next_cycle text;
  v_current_status text;
  v_is_cycle_active boolean;
  v_missing int;
  v_unexpected int;
  v_total_shares int;
  v_reserved_shares int;
  v_snapshots_count int;
  v_duplicate_commitments int;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  IF p_cycle_id IS NULL OR p_cycle_id !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'Invalid cycle ID format. Expected YYYY-MM.';
  END IF;

  -- Asia/Kolkata timezone evaluation
  v_now_ist := (now() AT TIME ZONE 'Asia/Kolkata');
  v_current_cycle := to_char(v_now_ist, 'YYYY-MM');
  v_next_cycle := to_char(v_now_ist + INTERVAL '1 month', 'YYYY-MM');

  -- Permitted initialization window: current calendar month and next month only
  IF p_cycle_id < v_current_cycle OR p_cycle_id > v_next_cycle THEN
    RAISE EXCEPTION 'Cannot initialize cycle %. Permitted initialization window is current (%) or next (%) month in Asia/Kolkata.',
                    p_cycle_id, v_current_cycle, v_next_cycle;
  END IF;

  -- Global mutex lock: Ensure row exists and is locked FOR UPDATE
  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Critical: Campaign settings lock row (key: main_campaign) is missing. Cannot acquire capacity lock.';
  END IF;

  -- Upsert cycle record
  INSERT INTO public.campaign_cycles (
    id, cycle_label, start_date, end_date, due_date,
    initialization_status, is_active
  ) VALUES (
    p_cycle_id,
    to_char(to_date(p_cycle_id, 'YYYY-MM'), 'FMMonth YYYY'),
    to_date(p_cycle_id || '-01', 'YYYY-MM-DD'),
    (to_date(p_cycle_id || '-01', 'YYYY-MM-DD') + INTERVAL '1 month - 1 day')::date,
    (to_date(p_cycle_id || '-01', 'YYYY-MM-DD') + INTERVAL '9 days')::date,
    'PENDING_INITIALIZATION',
    false
  ) ON CONFLICT (id) DO NOTHING;

  SELECT initialization_status, is_active INTO v_current_status, v_is_cycle_active
  FROM public.campaign_cycles WHERE id = p_cycle_id FOR UPDATE;

  -- If already INITIALIZED:
  IF v_current_status = 'INITIALIZED' THEN
    IF p_cycle_id = v_current_cycle AND v_is_cycle_active = false THEN
      -- Cycle was prepared in advance as next cycle, and current date has now entered this month.
      -- Before activation, run complete pre-activation validation suite:

      -- 1. Validate that every snapshot references a valid, eligible commitment with matching shares
      SELECT count(*) INTO v_unexpected FROM public.cycle_commitments cs
      WHERE cs.cycle_id = p_cycle_id
        AND NOT EXISTS (
          SELECT 1 FROM public.commitments c
          JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
          WHERE c.id = cs.commitment_id
            AND c.donor_profile_id = cs.donor_profile_id
            AND dp.is_active = true
            AND c.status IN ('ACTIVE', 'SCHEDULED')
            AND c.start_cycle_id <= p_cycle_id
            AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
            AND cs.committed_shares = c.shares_count
            AND cs.expected_amount = (c.shares_count * 250.00)
        );

      IF v_unexpected > 0 THEN
        RAISE EXCEPTION 'Cycle % activation blocked: % unexpected, orphaned or mismatched snapshot(s) detected.', p_cycle_id, v_unexpected;
      END IF;

      -- 2. Validate that no eligible commitment is missing a snapshot
      SELECT count(*) INTO v_missing FROM (
        SELECT c.donor_profile_id, c.id AS commitment_id, c.shares_count, (c.shares_count * 250.00)::numeric(12,2) AS expected_amount
        FROM public.commitments c
        JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
        WHERE dp.is_active = true
          AND c.status IN ('ACTIVE', 'SCHEDULED')
          AND c.start_cycle_id <= p_cycle_id
          AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
        EXCEPT
        SELECT cs.donor_profile_id, cs.commitment_id, cs.committed_shares, cs.expected_amount
        FROM public.cycle_commitments cs
        WHERE cs.cycle_id = p_cycle_id
      ) AS missing_rows;

      IF v_missing > 0 THEN
        RAISE EXCEPTION 'Cycle % activation blocked: % eligible commitment(s) are missing matching snapshots.', p_cycle_id, v_missing;
      END IF;

      -- 3. Validate arithmetic consistency
      IF EXISTS (
        SELECT 1 FROM public.cycle_commitments
        WHERE cycle_id = p_cycle_id AND expected_amount != (committed_shares * 250.00)
      ) THEN
        RAISE EXCEPTION 'Cycle % activation blocked: Snapshot contains invalid expected amounts.', p_cycle_id;
      END IF;

      -- 4. Validate 4,000-share capacity limit (includes eligible commitments and unexpired valid OFFERED reservations)
      SELECT COALESCE(sum(committed_shares), 0) INTO v_total_shares
      FROM public.cycle_commitments WHERE cycle_id = p_cycle_id;

      SELECT COALESCE(sum(requested_shares), 0) INTO v_reserved_shares
      FROM public.waitlist
      WHERE status = 'OFFERED'
        AND target_cycle_id = p_cycle_id
        AND invitation_expires_at > now()
        AND donor_profile_id NOT IN (
          SELECT donor_profile_id FROM public.cycle_commitments WHERE cycle_id = p_cycle_id
        );

      IF (v_total_shares + v_reserved_shares) > 4000 THEN
        RAISE EXCEPTION 'Cycle % activation blocked: Total shares % (committed: %, unexpired reserved: %) exceeds capacity limit of 4,000.',
                        p_cycle_id, (v_total_shares + v_reserved_shares), v_total_shares, v_reserved_shares;
      END IF;

      -- 5. Validate that no donor profile has multiple overlapping eligible commitments
      SELECT count(*) INTO v_duplicate_commitments FROM (
        SELECT c.donor_profile_id
        FROM public.commitments c
        JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
        WHERE dp.is_active = true
          AND c.status IN ('ACTIVE', 'SCHEDULED')
          AND c.start_cycle_id <= p_cycle_id
          AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
        GROUP BY c.donor_profile_id
        HAVING count(*) > 1
      ) AS dupes;

      IF v_duplicate_commitments > 0 THEN
        RAISE EXCEPTION 'Cycle % activation blocked: % donor profile(s) have multiple overlapping eligible commitments.', p_cycle_id, v_duplicate_commitments;
      END IF;

      -- Execute lifecycle transitions and activate ONLY after all validations succeed
      -- 1. Supersede ended commitments (Runs BEFORE activating scheduled to protect idx_commitments_single_active)
      UPDATE public.commitments
      SET status = 'SUPERSEDED', deactivated_at = now()
      WHERE status = 'ACTIVE'
        AND end_cycle_id IS NOT NULL
        AND end_cycle_id < p_cycle_id;

      -- 2. Activate scheduled commitments
      UPDATE public.commitments
      SET status = 'ACTIVE'
      WHERE status = 'SCHEDULED'
        AND start_cycle_id <= p_cycle_id
        AND (end_cycle_id IS NULL OR end_cycle_id >= p_cycle_id);

      -- 3. Deactivate any past scheduled commitments that ended before p_cycle_id
      UPDATE public.commitments
      SET status = 'DEACTIVATED', deactivated_at = now()
      WHERE status = 'SCHEDULED'
        AND end_cycle_id IS NOT NULL
        AND end_cycle_id < p_cycle_id;

      -- 4. Set cycle active
      UPDATE public.campaign_cycles
      SET is_active = (id = p_cycle_id);

      UPDATE public.campaign_cycles
      SET is_active = false
      WHERE id != p_cycle_id AND is_active = true;

      SELECT count(*) INTO v_snapshots_count FROM public.cycle_commitments WHERE cycle_id = p_cycle_id;

      RETURN jsonb_build_object(
        'success', true,
        'cycle_id', p_cycle_id,
        'activated_existing', true,
        'snapshots_count', v_snapshots_count,
        'total_shares', v_total_shares,
        'is_active', true
      );
    ELSE
      RETURN jsonb_build_object(
        'success', true,
        'cycle_id', p_cycle_id,
        'already_initialized', true,
        'is_active', v_is_cycle_active
      );
    END IF;
  END IF;

  IF v_current_status NOT IN ('PENDING_INITIALIZATION', 'FAILED') THEN
    RAISE EXCEPTION 'Cycle % is in an unexpected state: %. Manual review required.', p_cycle_id, v_current_status;
  END IF;

  UPDATE public.campaign_cycles SET initialization_status = 'INITIALIZING' WHERE id = p_cycle_id;

  -- Step A: Detect and reject conflicting existing snapshots
  IF EXISTS (
    SELECT 1 FROM public.cycle_commitments cs
    LEFT JOIN public.commitments c ON c.id = cs.commitment_id
    WHERE cs.cycle_id = p_cycle_id
      AND (
        c.id IS NULL
        OR c.donor_profile_id != cs.donor_profile_id
        OR cs.committed_shares != c.shares_count
        OR cs.expected_amount != (c.shares_count * 250.00)
      )
  ) THEN
    RAISE EXCEPTION 'Snapshot conflict detected: Existing cycle_commitments rows for cycle % differ from commitment definitions.', p_cycle_id;
  END IF;

  -- Step B: Snapshot Creation from Eligible Commitments
  INSERT INTO public.cycle_commitments (
    cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount
  )
  SELECT
    p_cycle_id, c.donor_profile_id, c.id, c.shares_count, (c.shares_count * 250.00)::numeric(12,2)
  FROM public.commitments c
  JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
  WHERE dp.is_active = true
    AND c.status IN ('ACTIVE', 'SCHEDULED')
    AND c.start_cycle_id <= p_cycle_id
    AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
  ON CONFLICT (cycle_id, donor_profile_id) DO NOTHING;

  -- Step C: Commitment Lifecycle Transitions (Executed strictly when activating the current active cycle)
  IF p_cycle_id = v_current_cycle THEN
    -- 1. Supersede ended commitments (Runs BEFORE activating scheduled to protect idx_commitments_single_active)
    UPDATE public.commitments
    SET status = 'SUPERSEDED', deactivated_at = now()
    WHERE status = 'ACTIVE'
      AND end_cycle_id IS NOT NULL
      AND end_cycle_id < p_cycle_id;

    -- 2. Activate scheduled commitments
    UPDATE public.commitments
    SET status = 'ACTIVE'
    WHERE status = 'SCHEDULED'
      AND start_cycle_id <= p_cycle_id
      AND (end_cycle_id IS NULL OR end_cycle_id >= p_cycle_id);

    -- 3. Deactivate any past scheduled commitments that ended before p_cycle_id
    UPDATE public.commitments
    SET status = 'DEACTIVATED', deactivated_at = now()
    WHERE status = 'SCHEDULED'
      AND end_cycle_id IS NOT NULL
      AND end_cycle_id < p_cycle_id;
  END IF;

  -- Step D: Field-Level Integrity Validation
  -- 1. Missing snapshots check
  SELECT count(*) INTO v_missing FROM (
    SELECT c.donor_profile_id, c.id AS commitment_id, c.shares_count, (c.shares_count * 250.00)::numeric(12,2) AS expected_amount
    FROM public.commitments c
    JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
    WHERE dp.is_active = true
      AND (
        (p_cycle_id = v_current_cycle AND c.status = 'ACTIVE')
        OR (p_cycle_id > v_current_cycle AND c.status IN ('ACTIVE', 'SCHEDULED'))
      )
      AND c.start_cycle_id <= p_cycle_id
      AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
    EXCEPT
    SELECT cs.donor_profile_id, cs.commitment_id, cs.committed_shares, cs.expected_amount
    FROM public.cycle_commitments cs
    WHERE cs.cycle_id = p_cycle_id
  ) AS missing_rows;

  IF v_missing > 0 THEN
    RAISE EXCEPTION 'Snapshot integrity failure: % eligible commitments are missing matching snapshots.', v_missing;
  END IF;

  -- 2. Unexpected snapshots check
  SELECT count(*) INTO v_unexpected FROM public.cycle_commitments cs
  WHERE cs.cycle_id = p_cycle_id
    AND NOT EXISTS (
      SELECT 1 FROM public.commitments c
      JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
      WHERE c.id = cs.commitment_id
        AND c.donor_profile_id = cs.donor_profile_id
        AND dp.is_active = true
        AND (
          (p_cycle_id = v_current_cycle AND c.status = 'ACTIVE')
          OR (p_cycle_id > v_current_cycle AND c.status IN ('ACTIVE', 'SCHEDULED'))
        )
        AND c.start_cycle_id <= p_cycle_id
        AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
        AND cs.committed_shares = c.shares_count
        AND cs.expected_amount = (c.shares_count * 250.00)
    );

  IF v_unexpected > 0 THEN
    RAISE EXCEPTION 'Snapshot integrity failure: % unexpected or mismatched snapshots found.', v_unexpected;
  END IF;

  -- 3. Arithmetic consistency check
  IF EXISTS (
    SELECT 1 FROM public.cycle_commitments
    WHERE cycle_id = p_cycle_id AND expected_amount != (committed_shares * 250.00)
  ) THEN
    RAISE EXCEPTION 'Snapshot arithmetic failure: Snapshot contains invalid expected amounts.';
  END IF;

  -- 4. Capacity limit verification (includes eligible commitments and unexpired valid OFFERED reservations)
  SELECT COALESCE(sum(committed_shares), 0) INTO v_total_shares
  FROM public.cycle_commitments WHERE cycle_id = p_cycle_id;

  SELECT COALESCE(sum(requested_shares), 0) INTO v_reserved_shares
  FROM public.waitlist
  WHERE status = 'OFFERED'
    AND target_cycle_id = p_cycle_id
    AND invitation_expires_at > now()
    AND donor_profile_id NOT IN (
      SELECT donor_profile_id FROM public.cycle_commitments WHERE cycle_id = p_cycle_id
    );

  IF (v_total_shares + v_reserved_shares) > 4000 THEN
    RAISE EXCEPTION 'Capacity violation: Total shares % (committed: %, unexpired reserved: %) exceeds limit of 4,000.',
                    (v_total_shares + v_reserved_shares), v_total_shares, v_reserved_shares;
  END IF;

  -- 5. No overlapping commitments check
  SELECT count(*) INTO v_duplicate_commitments FROM (
    SELECT c.donor_profile_id
    FROM public.commitments c
    JOIN public.donor_profiles dp ON dp.id = c.donor_profile_id
    WHERE dp.is_active = true
      AND c.status IN ('ACTIVE', 'SCHEDULED')
      AND c.start_cycle_id <= p_cycle_id
      AND (c.end_cycle_id IS NULL OR c.end_cycle_id >= p_cycle_id)
    GROUP BY c.donor_profile_id
    HAVING count(*) > 1
  ) AS dupes;

  IF v_duplicate_commitments > 0 THEN
    RAISE EXCEPTION 'Capacity integrity failure: % donor profile(s) have multiple overlapping eligible commitments in cycle %.', v_duplicate_commitments, p_cycle_id;
  END IF;

  -- Step E: Finalize Cycle (Active only if it is the current calendar month)
  UPDATE public.campaign_cycles
  SET initialization_status = 'INITIALIZED',
      is_active = (p_cycle_id = v_current_cycle)
  WHERE id = p_cycle_id;

  IF p_cycle_id = v_current_cycle THEN
    UPDATE public.campaign_cycles
    SET is_active = false
    WHERE id != p_cycle_id AND is_active = true;
  END IF;

  SELECT count(*) INTO v_snapshots_count FROM public.cycle_commitments WHERE cycle_id = p_cycle_id;

  RETURN jsonb_build_object(
    'success', true,
    'cycle_id', p_cycle_id,
    'snapshots_created', v_snapshots_count,
    'total_shares', v_total_shares,
    'is_active', (p_cycle_id = v_current_cycle)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.initialize_cycle_commitments(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.initialize_cycle_commitments(text) TO authenticated, service_role;


-- RPC: Expire Waitlist Offers Background Procedure
CREATE OR REPLACE FUNCTION public.process_expired_waitlist_offers()
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_count int;
BEGIN
  -- Administrative or server-side scheduler authorization
  IF NOT (
    public.is_admin()
    OR auth.role() = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  PERFORM 1 FROM public.campaign_admin_settings WHERE key = 'main_campaign' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Critical: Campaign settings lock row (key: main_campaign) is missing. Cannot acquire capacity lock.';
  END IF;

  UPDATE public.waitlist
  SET status = 'EXPIRED', updated_at = now()
  WHERE status = 'OFFERED'
    AND invitation_expires_at < now();

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.process_expired_waitlist_offers() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_expired_waitlist_offers() TO authenticated, service_role;

