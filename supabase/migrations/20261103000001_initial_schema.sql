-- ==============================================================================
-- Migration: 20261103000001_initial_schema.sql
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- Stage 2: Database Foundation & Schema Setup
-- ==============================================================================
-- Description:
-- Establishes the foundational relational schema, primary keys, foreign keys,
-- domain check constraints, and partial unique indexes for the platform.
-- Conforms strictly to the approved Stage 1 Technical Specification.
-- ==============================================================================

-- 1. Campaign Public Progress Table (Tier 1: Public progress progress & targets)
CREATE TABLE IF NOT EXISTS public.campaign_info (
  key text PRIMARY KEY CHECK (key = 'main_campaign'),
  max_shares int NOT NULL DEFAULT 4000 CHECK (max_shares = 4000),
  share_unit_price numeric(12,2) NOT NULL DEFAULT 250.00 CHECK (share_unit_price = 250.00),
  target_monthly_amount numeric(12,2) NOT NULL DEFAULT 1000000.00,
  trust_name text NOT NULL DEFAULT 'Al Athariya Educational Trust',
  CONSTRAINT chk_target_consistency CHECK (target_monthly_amount = (max_shares * share_unit_price))
);

-- 2. Donor Payment Instructions Table (Tier 2: Authenticated donors only via RPC)
CREATE TABLE IF NOT EXISTS public.payment_instructions (
  key text PRIMARY KEY CHECK (key = 'main_campaign'),
  bank_account_name text NOT NULL,
  bank_account_no text NOT NULL,
  bank_ifsc text NOT NULL,
  upi_id text NOT NULL,
  upi_qr_url text NOT NULL
);

-- 3. Campaign Admin Settings Table (Tier 3: Admin configuration & mutex lock)
CREATE TABLE IF NOT EXISTS public.campaign_admin_settings (
  key text PRIMARY KEY CHECK (key = 'main_campaign'),
  reminder_cooldown_hours int NOT NULL DEFAULT 48 CHECK (reminder_cooldown_hours >= 1),
  waitlist_offer_expiry_hours int NOT NULL DEFAULT 48 CHECK (waitlist_offer_expiry_hours >= 1),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 4. Shared Admin Account Registry
CREATE TABLE IF NOT EXISTS public.admin_account (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  label text NOT NULL DEFAULT 'Trust Officers Shared Admin',
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 5. Donor Profiles Table (Separates Auth Account from Individual Donor Identity)
CREATE TABLE IF NOT EXISTS public.donor_profiles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  full_name text NOT NULL CHECK (char_length(trim(full_name)) >= 2),
  phone_number text NOT NULL CHECK (phone_number ~ '^\+?[0-9]{10,15}$'),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_donor_profiles_account_id ON public.donor_profiles(account_id);
CREATE INDEX IF NOT EXISTS idx_donor_profiles_phone ON public.donor_profiles(phone_number);

-- 6. Commitments Table (Active and scheduled share commitments)
CREATE TABLE IF NOT EXISTS public.commitments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE RESTRICT,
  shares_count int NOT NULL CHECK (shares_count >= 1 AND shares_count <= 4000),
  status text NOT NULL CHECK (status IN ('ACTIVE', 'SCHEDULED', 'SUPERSEDED', 'DEACTIVATED')),
  start_cycle_id text NOT NULL CHECK (start_cycle_id ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  end_cycle_id text NULL CHECK (end_cycle_id IS NULL OR end_cycle_id ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  deactivated_at timestamptz NULL,
  CONSTRAINT chk_cycle_order CHECK (end_cycle_id IS NULL OR end_cycle_id >= start_cycle_id)
);

-- Enforces at most ONE ACTIVE commitment per donor profile at any given time
CREATE UNIQUE INDEX IF NOT EXISTS idx_commitments_single_active
  ON public.commitments(donor_profile_id)
  WHERE (status = 'ACTIVE');

CREATE INDEX IF NOT EXISTS idx_commitments_donor_profile_id ON public.commitments(donor_profile_id);
CREATE INDEX IF NOT EXISTS idx_commitments_status_cycles ON public.commitments(status, start_cycle_id, end_cycle_id);

-- 7. Campaign Cycles Table (Calendar month cycles YYYY-MM)
CREATE TABLE IF NOT EXISTS public.campaign_cycles (
  id text PRIMARY KEY CHECK (id ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  cycle_label text NOT NULL,
  start_date date NOT NULL,
  end_date date NOT NULL,
  due_date date NOT NULL,
  initialization_status text NOT NULL DEFAULT 'PENDING_INITIALIZATION'
    CHECK (initialization_status IN ('PENDING_INITIALIZATION', 'INITIALIZING', 'INITIALIZED', 'FAILED')),
  is_active boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_cycle_dates CHECK (end_date >= start_date AND due_date >= start_date AND due_date <= end_date)
);

CREATE INDEX IF NOT EXISTS idx_campaign_cycles_status ON public.campaign_cycles(initialization_status, is_active);

-- 8. Cycle Commitments Table (Authoritative immutable monthly snapshots)
CREATE TABLE IF NOT EXISTS public.cycle_commitments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  cycle_id text NOT NULL REFERENCES public.campaign_cycles(id) ON DELETE RESTRICT,
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE RESTRICT,
  commitment_id uuid NOT NULL REFERENCES public.commitments(id) ON DELETE RESTRICT,
  committed_shares int NOT NULL CHECK (committed_shares >= 1 AND committed_shares <= 4000),
  expected_amount numeric(12,2) NOT NULL CHECK (expected_amount = (committed_shares * 250.00)),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_cycle_donor UNIQUE (cycle_id, donor_profile_id),
  CONSTRAINT uq_cycle_commitment UNIQUE (cycle_id, commitment_id)
);

CREATE INDEX IF NOT EXISTS idx_cycle_commitments_cycle_id ON public.cycle_commitments(cycle_id);
CREATE INDEX IF NOT EXISTS idx_cycle_commitments_donor_profile_id ON public.cycle_commitments(donor_profile_id);

-- 9. Transaction Reference Registry Table (Cross-workflow atomic reference uniqueness)
CREATE TABLE IF NOT EXISTS public.transaction_reference_registry (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_type text NOT NULL CHECK (source_type IN ('RECURRING_CLAIM', 'GUEST_DONATION')),
  source_id uuid NOT NULL,
  payment_method text NOT NULL CHECK (payment_method IN ('UPI', 'BANK_TRANSFER')),
  reference_no text NOT NULL CHECK (char_length(trim(reference_no)) >= 4),
  canonical_reference text NOT NULL CHECK (char_length(canonical_reference) >= 4),
  status text NOT NULL DEFAULT 'LOCKED' CHECK (status IN ('LOCKED', 'RELEASED', 'PERMANENTLY_REVOKED')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Atomic uniqueness: Prevents concurrent use or reuse of locked or permanently revoked references
-- Applies globally across both UPI and bank transfers to prevent cross-method duplicate claims
CREATE UNIQUE INDEX IF NOT EXISTS idx_atomic_transaction_reference
  ON public.transaction_reference_registry(canonical_reference)
  WHERE (status IN ('LOCKED', 'PERMANENTLY_REVOKED'));

CREATE INDEX IF NOT EXISTS idx_reference_registry_source ON public.transaction_reference_registry(source_id);

-- 10. Payment Claims Table (Donor claims for recurring share payments)
CREATE TABLE IF NOT EXISTS public.payment_claims (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE RESTRICT,
  cycle_id text NOT NULL REFERENCES public.campaign_cycles(id) ON DELETE RESTRICT,
  commitment_id uuid NOT NULL REFERENCES public.commitments(id) ON DELETE RESTRICT,
  claimed_amount numeric(12,2) NOT NULL CHECK (claimed_amount > 0 AND claimed_amount = (shares_covered * 250.00)),
  shares_covered int NOT NULL CHECK (shares_covered >= 1 AND shares_covered <= 4000),
  payment_method text NOT NULL CHECK (payment_method IN ('UPI', 'BANK_TRANSFER')),
  reference_no text NOT NULL,
  receipt_url text NULL,
  notes text NULL,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'VERIFIED', 'REJECTED', 'REVERSED')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Prevents duplicate concurrent or active claims for the same donor and cycle
CREATE UNIQUE INDEX IF NOT EXISTS idx_payment_claims_single_active
  ON public.payment_claims(donor_profile_id, cycle_id)
  WHERE (status IN ('PENDING', 'VERIFIED'));

CREATE INDEX IF NOT EXISTS idx_payment_claims_donor_cycle ON public.payment_claims(donor_profile_id, cycle_id);
CREATE INDEX IF NOT EXISTS idx_payment_claims_status ON public.payment_claims(status);

-- 11. Verified Payments Table (Financial ledger of verified contributions)
CREATE TABLE IF NOT EXISTS public.verified_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  claim_id uuid NOT NULL UNIQUE REFERENCES public.payment_claims(id) ON DELETE RESTRICT,
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE RESTRICT,
  cycle_id text NOT NULL REFERENCES public.campaign_cycles(id) ON DELETE RESTRICT,
  verified_amount numeric(12,2) NOT NULL CHECK (verified_amount > 0),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVERSED')),
  verified_by uuid NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  verified_at timestamptz NOT NULL DEFAULT now(),
  notes text NULL
);

CREATE INDEX IF NOT EXISTS idx_verified_payments_cycle_status ON public.verified_payments(cycle_id, status);
CREATE INDEX IF NOT EXISTS idx_verified_payments_donor ON public.verified_payments(donor_profile_id);

-- 12. Payment Reversals Table (Audit ledger for reversed payments)
CREATE TABLE IF NOT EXISTS public.payment_reversals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  verified_payment_id uuid NOT NULL UNIQUE REFERENCES public.verified_payments(id) ON DELETE RESTRICT,
  reversed_by uuid NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  reason text NOT NULL CHECK (char_length(trim(reason)) >= 5),
  reversed_at timestamptz NOT NULL DEFAULT now()
);

-- 13. Waitlist Table (Queue for prospective commitments)
CREATE TABLE IF NOT EXISTS public.waitlist (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE RESTRICT,
  requested_shares int NOT NULL CHECK (requested_shares >= 1 AND requested_shares <= 4000),
  target_cycle_id text NOT NULL CHECK (target_cycle_id ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
  status text NOT NULL DEFAULT 'WAITING' CHECK (status IN ('WAITING', 'OFFERED', 'ACCEPTED', 'EXPIRED', 'REJECTED')),
  invitation_sent_at timestamptz NULL,
  invitation_expires_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Enforces at most one outstanding OFFERED reservation per donor profile and target cycle
CREATE UNIQUE INDEX IF NOT EXISTS idx_waitlist_active_offer
  ON public.waitlist(donor_profile_id, target_cycle_id)
  WHERE (status = 'OFFERED');

CREATE INDEX IF NOT EXISTS idx_waitlist_status_target ON public.waitlist(status, target_cycle_id);

-- 14. Guest Donations Table (One-off voluntary donations)
CREATE TABLE IF NOT EXISTS public.guest_donations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  donor_name text NOT NULL CHECK (char_length(trim(donor_name)) >= 2),
  phone_number text NOT NULL CHECK (phone_number ~ '^\+?[0-9]{10,15}$'),
  email text NULL,
  amount numeric(12,2) NOT NULL CHECK (amount >= 10.00),
  payment_method text NOT NULL CHECK (payment_method IN ('UPI', 'BANK_TRANSFER')),
  reference_no text NOT NULL,
  receipt_url text NULL,
  notes text NULL,
  status text NOT NULL DEFAULT 'REPORTED' CHECK (status IN ('REPORTED', 'VERIFIED', 'REJECTED')),
  verified_at timestamptz NULL,
  verified_by uuid NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_guest_donations_status ON public.guest_donations(status);

-- 15. Push Subscriptions Table (Web Push VAPID endpoints)
CREATE TABLE IF NOT EXISTS public.push_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  endpoint text NOT NULL,
  p256dh text NOT NULL,
  auth_key text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  user_agent text NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uq_account_endpoint UNIQUE (account_id, endpoint)
);

CREATE INDEX IF NOT EXISTS idx_push_subs_account_active ON public.push_subscriptions(account_id, is_active);

-- 16. Reminder Logs Table (Web Push dispatch records)
CREATE TABLE IF NOT EXISTS public.reminder_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE CASCADE,
  cycle_id text NOT NULL REFERENCES public.campaign_cycles(id) ON DELETE CASCADE,
  reminder_type text NOT NULL,
  channel text NOT NULL DEFAULT 'WEB_PUSH' CHECK (channel = 'WEB_PUSH'),
  delivery_status text NOT NULL CHECK (delivery_status IN ('ACCEPTED_BY_SERVICE', 'DEVICE_ACKNOWLEDGED', 'FAILED')),
  error_message text NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_reminder_logs_donor_cycle ON public.reminder_logs(donor_profile_id, cycle_id, delivery_status, created_at);

-- 17. Profile Link Requests Table (Account-to-profile claim approvals)
CREATE TABLE IF NOT EXISTS public.profile_link_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  requester_account_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  donor_profile_id uuid NOT NULL REFERENCES public.donor_profiles(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'APPROVED', 'REJECTED')),
  reviewed_by uuid NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  reviewed_at timestamptz NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_link_requests_requester ON public.profile_link_requests(requester_account_id, status);
-- Prevents two concurrent pending requests from claiming the same donor profile
CREATE UNIQUE INDEX IF NOT EXISTS idx_link_requests_single_pending
  ON public.profile_link_requests(donor_profile_id)
  WHERE (status = 'PENDING');

-- 18. Cycle Initialization Logs Table (Edge Function execution log)
CREATE TABLE IF NOT EXISTS public.cycle_initialization_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  cycle_id text NOT NULL,
  status text NOT NULL CHECK (status IN ('SUCCESS', 'FAILED')),
  snapshots_created int NOT NULL DEFAULT 0,
  error_message text NULL,
  details jsonb NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_cycle_init_logs_cycle ON public.cycle_initialization_logs(cycle_id, status);

-- 19. Audit Logs Table (Append-only audit trail)
CREATE TABLE IF NOT EXISTS public.audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  action text NOT NULL,
  target_type text NOT NULL,
  target_id text NOT NULL,
  details jsonb NULL,
  ip_address inet NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_actor ON public.audit_logs(actor_id, created_at);
CREATE INDEX IF NOT EXISTS idx_audit_logs_target ON public.audit_logs(target_type, target_id);

-- 20. Guest Donation Rate Limits Table (Anonymous abuse prevention)
CREATE TABLE IF NOT EXISTS public.guest_donation_rate_limits (
  ip_address text NOT NULL,
  window_start timestamptz NOT NULL,
  request_count int NOT NULL DEFAULT 1,
  PRIMARY KEY (ip_address, window_start)
);

CREATE INDEX IF NOT EXISTS idx_guest_rate_limits_window ON public.guest_donation_rate_limits(window_start);


