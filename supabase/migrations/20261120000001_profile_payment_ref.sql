-- Stable short payment reference per donor profile (6 characters, e.g. K7M4XQ).
-- Shown to registered users and put in the UPI note. It is a hint for the admin, NEVER proof of payment:
-- payments are verified against the bank statement (amount, UTR, payer name).
--
-- Design:
--  * donor_profiles.payment_ref is nullable only because the code is assigned right after the insert
--    (AFTER INSERT trigger -> generate_payment_ref). That lets generate_payment_ref really retry on
--    unique_violation, which a BEFORE INSERT trigger cannot do. Every insert path gets a code.
--  * Alphabet has no I, L, O, 0, 1 (31 symbols, 31^6 is about 887 million values).
--  * The code can be set once (NULL -> value, used by the backfill) and never changes afterwards.

-- 1. Column, format check, uniqueness
ALTER TABLE public.donor_profiles ADD COLUMN IF NOT EXISTS payment_ref text NULL;

ALTER TABLE public.donor_profiles
  ADD CONSTRAINT chk_donor_profiles_payment_ref_fmt
  CHECK (payment_ref IS NULL OR payment_ref ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$');

ALTER TABLE public.donor_profiles
  ADD CONSTRAINT uq_donor_profiles_payment_ref UNIQUE (payment_ref);

-- 2. Generator: assigns a code to a profile that has none, retrying on unique_violation.
--    Returns the profile's code (existing or new). Internal: not callable by clients.
CREATE OR REPLACE FUNCTION public.generate_payment_ref(p_profile_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  c_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_ref text;
  v_i int;
  v_attempts int := 0;
  v_rows int;
BEGIN
  IF p_profile_id IS NULL THEN
    RAISE EXCEPTION 'Profile ID is required.';
  END IF;

  LOOP
    v_ref := '';
    FOR v_i IN 1..6 LOOP
      v_ref := v_ref || substr(c_alphabet, 1 + floor(random() * length(c_alphabet))::int, 1);
    END LOOP;

    BEGIN
      UPDATE public.donor_profiles
      SET payment_ref = v_ref
      WHERE id = p_profile_id AND payment_ref IS NULL;
      GET DIAGNOSTICS v_rows = ROW_COUNT;
      IF v_rows = 0 THEN
        -- Nothing to assign: the profile already has a code (or does not exist).
        SELECT payment_ref INTO v_ref FROM public.donor_profiles WHERE id = p_profile_id;
      END IF;
      RETURN v_ref;
    EXCEPTION WHEN unique_violation THEN
      v_attempts := v_attempts + 1;
      IF v_attempts >= 50 THEN
        RAISE EXCEPTION 'Could not generate a unique payment reference after % attempts.', v_attempts;
      END IF;
    END;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_payment_ref(uuid) FROM PUBLIC, anon, authenticated;

-- 3. Backfill existing profiles
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT id FROM public.donor_profiles WHERE payment_ref IS NULL LOOP
    PERFORM public.generate_payment_ref(r.id);
  END LOOP;
END;
$$;

-- 4. Every new profile gets a code right after the insert
CREATE OR REPLACE FUNCTION public.trg_donor_profiles_assign_payment_ref()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.payment_ref IS NULL THEN
    PERFORM public.generate_payment_ref(NEW.id);
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_donor_profiles_assign_payment_ref() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_donor_profiles_assign_payment_ref ON public.donor_profiles;
CREATE TRIGGER trg_donor_profiles_assign_payment_ref
AFTER INSERT ON public.donor_profiles
FOR EACH ROW EXECUTE FUNCTION public.trg_donor_profiles_assign_payment_ref();

-- 5. The code is stable: NULL -> value is allowed (backfill), every later change is blocked
CREATE OR REPLACE FUNCTION public.trg_donor_profiles_payment_ref_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF OLD.payment_ref IS NOT NULL AND NEW.payment_ref IS DISTINCT FROM OLD.payment_ref THEN
    RAISE EXCEPTION 'payment_ref cannot be changed once set.';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_donor_profiles_payment_ref_immutable() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_donor_profiles_payment_ref_immutable ON public.donor_profiles;
CREATE TRIGGER trg_donor_profiles_payment_ref_immutable
BEFORE UPDATE OF payment_ref ON public.donor_profiles
FOR EACH ROW EXECUTE FUNCTION public.trg_donor_profiles_payment_ref_immutable();

-- 6. get_my_current_status: same as 20261111000001 plus payment_ref
CREATE OR REPLACE FUNCTION public.get_my_current_status(p_profile_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_profile public.donor_profiles%ROWTYPE;
  v_cycle text := public.current_cycle_id();
  v_shares int;
  v_amount numeric(12,2);
  v_has_snapshot boolean;
  v_claim_status text;
  v_status text;
  v_next_shares int;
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

  SELECT status INTO v_claim_status
  FROM public.payment_claims
  WHERE donor_profile_id = p_profile_id AND cycle_id = v_cycle
  ORDER BY (status IN ('PENDING', 'VERIFIED')) DESC, created_at DESC
  LIMIT 1;

  v_status := CASE v_claim_status
    WHEN 'PENDING' THEN 'PENDING'
    WHEN 'VERIFIED' THEN 'VERIFIED'
    WHEN 'REJECTED' THEN 'REJECTED'
    ELSE 'NOT_PAID'
  END;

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
    'payment_ref', v_profile.payment_ref
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_current_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;

-- 7. admin_list_payments: same as 20261111000001 plus payment_ref as the last column, so the admin sees
--    the reference (a hint) next to the UTR (reference_no). The return type changes, so drop and recreate.
DROP FUNCTION IF EXISTS public.admin_list_payments(text, text, text, int, int);

CREATE FUNCTION public.admin_list_payments(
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
  reference_no text,
  payment_ref text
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
  SELECT q.pid, q.pname, q.pcare, q.pshares, q.pamount, q.pstatus, q.claim_id, q.claim_ref, q.pref
  FROM (
    SELECT
      dp.id AS pid,
      dp.full_name AS pname,
      dp.care_of AS pcare,
      e.eff_shares AS pshares,
      e.eff_amount AS pamount,
      (CASE lc.status
         WHEN 'PENDING' THEN 'PENDING'
         WHEN 'VERIFIED' THEN 'VERIFIED'
         WHEN 'REJECTED' THEN 'REJECTED'
         ELSE 'NOT_PAID'
       END)::text AS pstatus,
      lc.id AS claim_id,
      lc.reference_no AS claim_ref,
      dp.payment_ref AS pref
    FROM public.cycle_commitments cc
    JOIN public.donor_profiles dp ON dp.id = cc.donor_profile_id
    CROSS JOIN LATERAL public.cycle_effective_commitment(cc.cycle_id, cc.donor_profile_id) e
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

REVOKE ALL ON FUNCTION public.admin_list_payments(text, text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_payments(text, text, text, int, int) TO authenticated, service_role;
