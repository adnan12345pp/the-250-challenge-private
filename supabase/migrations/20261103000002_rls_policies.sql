-- ==============================================================================
-- Migration: 20261103000002_rls_policies.sql
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- Stage 2: Database Foundation — Row Level Security (RLS) Policies
-- ==============================================================================
-- Description:
-- Enables Row Level Security on all tables and implements strict least-privilege
-- access controls matching the approved Stage 1 Specification RLS Matrix.
-- Direct table mutations by unprivileged users are blocked; all writes must
-- pass through authorized SECURITY DEFINER RPCs.
-- ==============================================================================

-- 0. Helper Function: is_admin()
-- Returns true if the currently authenticated user exists in public.admin_account
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
STABLE
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.admin_account
    WHERE user_id = auth.uid()
  );
$$;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_admin() TO anon, authenticated;

-- ==============================================================================
-- 1. campaign_info (Tier 1: Public progress progress & targets)
-- ==============================================================================
ALTER TABLE public.campaign_info ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Public can view campaign targets"
  ON public.campaign_info
  FOR SELECT
  TO anon, authenticated
  USING (true);

CREATE POLICY "Admin can modify campaign targets"
  ON public.campaign_info
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ==============================================================================
-- 2. payment_instructions (Tier 2: Authenticated donors only via RPC)
-- ==============================================================================
ALTER TABLE public.payment_instructions ENABLE ROW LEVEL SECURITY;
-- No public or direct authenticated policies created.
-- All direct REST operations are denied (default deny).
-- Access is strictly controlled via get_payment_instructions() RPC.

-- ==============================================================================
-- 3. campaign_admin_settings (Tier 3: Admin configuration & mutex lock)
-- ==============================================================================
ALTER TABLE public.campaign_admin_settings ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin manages campaign settings"
  ON public.campaign_admin_settings
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ==============================================================================
-- 4. admin_account (Shared admin account registry)
-- ==============================================================================
ALTER TABLE public.admin_account ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin can view admin accounts"
  ON public.admin_account
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Mutations denied to all roles via REST; provisioned out-of-band / via seed script.

-- ==============================================================================
-- 5. donor_profiles (Separates auth account from donor identity)
-- ==============================================================================
ALTER TABLE public.donor_profiles ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own profiles or admin views all"
  ON public.donor_profiles
  FOR SELECT
  TO authenticated
  USING (
    (account_id = auth.uid() AND account_id IS NOT NULL)
    OR public.is_admin()
  );

CREATE POLICY "Authenticated users can create own donor profile"
  ON public.donor_profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (account_id = auth.uid());

-- Direct UPDATE and DELETE are denied to prevent modifying account_id, is_active, etc.
-- Profile updates are strictly routed through update_donor_profile() RPC.

-- ==============================================================================
-- 6. commitments (Active and scheduled share commitments)
-- ==============================================================================
ALTER TABLE public.commitments ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own commitments or admin views all"
  ON public.commitments
  FOR SELECT
  TO authenticated
  USING (
    donor_profile_id IN (
      SELECT id FROM public.donor_profiles WHERE account_id = auth.uid()
    )
    OR public.is_admin()
  );

-- Direct INSERT, UPDATE, DELETE denied. Modifications handled exclusively via RPCs.

-- ==============================================================================
-- 7. campaign_cycles (Calendar month cycles YYYY-MM)
-- ==============================================================================
ALTER TABLE public.campaign_cycles ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Public can view campaign cycles"
  ON public.campaign_cycles
  FOR SELECT
  TO anon, authenticated
  USING (true);

CREATE POLICY "Admin can manage campaign cycles"
  ON public.campaign_cycles
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ==============================================================================
-- 8. cycle_commitments (Authoritative immutable monthly snapshots)
-- ==============================================================================
ALTER TABLE public.cycle_commitments ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own cycle snapshots or admin views all"
  ON public.cycle_commitments
  FOR SELECT
  TO authenticated
  USING (
    donor_profile_id IN (
      SELECT id FROM public.donor_profiles WHERE account_id = auth.uid()
    )
    OR public.is_admin()
  );

-- Direct mutations denied. Snapshots are created strictly via initialize_cycle_commitments() RPC.

-- ==============================================================================
-- 9. transaction_reference_registry (Cross-workflow reference uniqueness)
-- ==============================================================================
ALTER TABLE public.transaction_reference_registry ENABLE ROW LEVEL SECURITY;
-- No policies granted to authenticated or anon. Internal to SECURITY DEFINER RPCs only.

-- ==============================================================================
-- 10. payment_claims (Donor claims for recurring share payments)
-- ==============================================================================
ALTER TABLE public.payment_claims ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own payment claims or admin views all"
  ON public.payment_claims
  FOR SELECT
  TO authenticated
  USING (
    donor_profile_id IN (
      SELECT id FROM public.donor_profiles WHERE account_id = auth.uid()
    )
    OR public.is_admin()
  );

-- Direct INSERT, UPDATE, DELETE denied. Handled exclusively via submit_payment_claim() and admin RPCs.

-- ==============================================================================
-- 11. verified_payments (Financial ledger of verified contributions)
-- ==============================================================================
ALTER TABLE public.verified_payments ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own verified payments or admin views all"
  ON public.verified_payments
  FOR SELECT
  TO authenticated
  USING (
    donor_profile_id IN (
      SELECT id FROM public.donor_profiles WHERE account_id = auth.uid()
    )
    OR public.is_admin()
  );

-- Direct mutations denied. Handled exclusively via verify_payment_claim() RPC.

-- ==============================================================================
-- 12. payment_reversals (Audit ledger for reversed payments)
-- ==============================================================================
ALTER TABLE public.payment_reversals ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin can view payment reversals"
  ON public.payment_reversals
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Direct mutations denied. Handled exclusively via reverse_verified_payment() RPC.

-- ==============================================================================
-- 13. waitlist (Queue for prospective commitments)
-- ==============================================================================
ALTER TABLE public.waitlist ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own waitlist entries or admin views all"
  ON public.waitlist
  FOR SELECT
  TO authenticated
  USING (
    donor_profile_id IN (
      SELECT id FROM public.donor_profiles WHERE account_id = auth.uid()
    )
    OR public.is_admin()
  );

-- Direct mutations denied. Handled via commit_shares() and accept_waitlist_offer() RPCs.

-- ==============================================================================
-- 14. guest_donations (One-off voluntary donations)
-- ==============================================================================
ALTER TABLE public.guest_donations ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin can view guest donations"
  ON public.guest_donations
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Direct anonymous or authenticated INSERT/UPDATE/DELETE denied.
-- Submissions pass strictly through submit_guest_donation() RPC.

-- ==============================================================================
-- 15. push_subscriptions (Web Push VAPID endpoints)
-- ==============================================================================
ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users view own push subscriptions"
  ON public.push_subscriptions
  FOR SELECT
  TO authenticated
  USING (account_id = auth.uid());

CREATE POLICY "Users create own push subscriptions"
  ON public.push_subscriptions
  FOR INSERT
  TO authenticated
  WITH CHECK (account_id = auth.uid());

CREATE POLICY "Users update own push subscriptions"
  ON public.push_subscriptions
  FOR UPDATE
  TO authenticated
  USING (account_id = auth.uid())
  WITH CHECK (account_id = auth.uid());

CREATE POLICY "Users delete own push subscriptions"
  ON public.push_subscriptions
  FOR DELETE
  TO authenticated
  USING (account_id = auth.uid());

CREATE POLICY "Admin manages all push subscriptions"
  ON public.push_subscriptions
  FOR ALL
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ==============================================================================
-- 16. reminder_logs (Web Push dispatch records)
-- ==============================================================================
ALTER TABLE public.reminder_logs ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Donors view own reminder logs or admin views all"
  ON public.reminder_logs
  FOR SELECT
  TO authenticated
  USING (
    donor_profile_id IN (
      SELECT id FROM public.donor_profiles WHERE account_id = auth.uid()
    )
    OR public.is_admin()
  );

-- Direct mutations denied. Handled via reminder dispatch procedures.

-- ==============================================================================
-- 17. profile_link_requests (Account-to-profile claim approvals)
-- ==============================================================================
ALTER TABLE public.profile_link_requests ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users view own link requests or admin views all"
  ON public.profile_link_requests
  FOR SELECT
  TO authenticated
  USING (
    requester_account_id = auth.uid()
    OR public.is_admin()
  );

-- Direct INSERT, UPDATE, DELETE denied.
-- Link requests must pass exclusively through request_profile_link() RPC (which enforces blind checks)
-- and approvals must pass exclusively through approve_profile_link() RPC.

-- ==============================================================================
-- 18. cycle_initialization_logs (Edge Function execution log)
-- ==============================================================================
ALTER TABLE public.cycle_initialization_logs ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin can view cycle initialization logs"
  ON public.cycle_initialization_logs
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Direct mutations denied via client roles (Edge Function uses service_role key).

-- ==============================================================================
-- 19. audit_logs (Append-only audit trail)
-- ==============================================================================
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Admin can view audit logs"
  ON public.audit_logs
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Direct mutations denied to all client roles. Handled via SECURITY DEFINER RPCs and triggers.

-- ==============================================================================
-- 20. guest_donation_rate_limits (Anonymous abuse prevention)
-- ==============================================================================
ALTER TABLE public.guest_donation_rate_limits ENABLE ROW LEVEL SECURITY;
-- No client policies. Accessed exclusively via submit_guest_donation() SECURITY DEFINER RPC.

-- ==============================================================================
-- SECTION 21: EXPLICIT TABLE PRIVILEGE AUDIT (DEFENSE-IN-DEPTH)
-- ==============================================================================
-- Enforces that even if RLS is bypassed or misconfigured, table-level SQL privileges
-- strictly block unauthorized direct REST queries and mutations.

-- 1. Strictly internal tables (Accessible ONLY by SECURITY DEFINER RPCs / service_role)
REVOKE ALL ON TABLE public.transaction_reference_registry FROM anon, authenticated, PUBLIC;
REVOKE ALL ON TABLE public.payment_instructions FROM anon, authenticated, PUBLIC;
REVOKE ALL ON TABLE public.guest_donation_rate_limits FROM anon, authenticated, PUBLIC;
REVOKE ALL ON TABLE public.campaign_admin_settings FROM anon, PUBLIC;
REVOKE ALL ON TABLE public.admin_account FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.admin_account FROM authenticated;

-- 2. Audit and reversal ledgers (Strictly append-only / read-only for admin)
REVOKE ALL ON TABLE public.audit_logs FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.audit_logs FROM authenticated;
REVOKE ALL ON TABLE public.payment_reversals FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.payment_reversals FROM authenticated;
REVOKE ALL ON TABLE public.cycle_initialization_logs FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.cycle_initialization_logs FROM authenticated;

-- 3. Workflow tables with restricted mutations (Mutations through authorized RPCs only)
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.commitments FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.cycle_commitments FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.payment_claims FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.verified_payments FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.waitlist FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.guest_donations FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.profile_link_requests FROM anon, authenticated;
REVOKE UPDATE, DELETE, TRUNCATE ON TABLE public.donor_profiles FROM anon, authenticated;


