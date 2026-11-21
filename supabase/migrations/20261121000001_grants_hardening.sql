-- Grants hardening: least privilege for the API roles (anon, authenticated).
--
-- Why: Supabase hands new tables and functions to anon / authenticated / service_role by default, so the API
-- roles held INSERT/UPDATE/DELETE/TRUNCATE (and more) on most tables, held back only by RLS. All writes in this
-- project go through SECURITY DEFINER RPCs, and the app reads one table directly (donor_profiles), so the
-- grants below are the minimum. RLS policies stay in place as defence in depth.
--
-- Decisions (see docs/decisions-2026-11-17.md, item 12):
--   anon           no table privileges at all (guests use two SECURITY DEFINER RPCs).
--   authenticated  SELECT on donor_profiles (used by the app) and notifications (own rows; the notifications screen
--                  has no list RPC yet). Nothing else, and never a write, TRUNCATE, REFERENCES or TRIGGER privilege.
--   service_role   unchanged (keeps everything).
-- is_admin() is already SECURITY DEFINER with a fixed search_path, so it reads admin_account as the owner and no
-- client needs SELECT on admin_account.
--
-- Idempotent: every statement can run again.

-- ==============================================================================
-- 1. Tables and sequences
-- ==============================================================================
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public.donor_profiles TO authenticated;
GRANT SELECT ON TABLE public.notifications TO authenticated;

-- ==============================================================================
-- 2. Functions: revoke from everything, then grant the allowlist explicitly.
--    Only project functions are touched (functions owned by extensions are skipped). service_role keeps EXECUTE.
-- ==============================================================================
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.sig);
  END LOOP;
END;
$$;

-- Public by design (guest screens): anon and authenticated
GRANT EXECUTE ON FUNCTION public.get_guest_upi_info() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_public_campaign_stats() TO anon, authenticated;

-- Signed-in user RPCs (each checks auth.uid() inside). is_admin() is also evaluated by RLS policy expressions.
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_current_status(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_payment_instructions() TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_notification_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_donor_profile(text, text, text, integer, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_share_change(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.deactivate_donor_profile(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reactivate_donor_profile(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_payment_claim(uuid, text, text, text, text, text) TO authenticated;

-- Admin RPCs (the shared admin is an authenticated user; each function checks is_admin() or service_role inside)
GRANT EXECUTE ON FUNCTION public.admin_dashboard_summary() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_payments(text, text, text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_list_profiles(text, text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_payment_history(text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_send_notification(text, uuid[], text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_send_reminders(text, uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.bulk_reject_claims(uuid[], text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.bulk_verify_claims(uuid[], text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.initialize_cycle_commitments(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reject_payment_claim(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_verified_payment(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.verify_payment_claim(uuid, text) TO authenticated;

-- Deliberately NOT granted to the API roles any more:
--   current_cycle_id(), next_cycle_id()      pure date helpers, no client uses them (definer functions call them as owner)
--   enforce_table_immutability()             trigger function; the DML user never needs EXECUTE on it
--   is_admin() for anon                      returns false for anon anyway; anon has no policy that evaluates it

-- ==============================================================================
-- 3. update_donor_profile(id, name, phone): ADMIN ONLY.
--    Before, an account owner could change phone_number through the API. Owners get update_donor_profile_details
--    (name and C/o only) in the next stage. Same signature and validation; only the authorization changed.
-- ==============================================================================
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
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized: Authentication required.';
  END IF;

  -- Checked before anything else, so a non-admin learns nothing about the profile.
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Unauthorized: Administrative privileges required.';
  END IF;

  PERFORM 1 FROM public.donor_profiles WHERE id = p_profile_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Donor profile not found.';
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

REVOKE ALL ON FUNCTION public.update_donor_profile(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_donor_profile(uuid, text, text) TO authenticated;

-- ==============================================================================
-- 4. Default privileges for NEW objects created by postgres (migrations and the SQL editor run as postgres):
--    the API roles get nothing automatically; every new table or function needs an explicit GRANT and a decision
--    in supabase/tests/16_grants_guard.sql. service_role keeps its defaults. This does not touch existing objects.
--    Objects created by supabase_admin (extensions, Supabase internals) are outside our control; the catalog test
--    is the real guard.
-- ==============================================================================
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon, authenticated;
-- PostgreSQL gives PUBLIC EXECUTE on new functions by default; only the global form can remove that.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
