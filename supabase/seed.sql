-- ==============================================================================
-- Development Seed Data: The 250 Challenge
-- Al Athariya Educational Trust
-- ==============================================================================
-- WARNING:
-- This file contains ONLY local development placeholders and baseline configuration.
-- It must NEVER be executed against staging or production databases.
-- Placeholder payment coordinates must NEVER overwrite real institutional accounts.
-- ==============================================================================

-- 1. Campaign Public Configuration (Tier 1)
INSERT INTO public.campaign_info (
  key, max_shares, share_unit_price, target_monthly_amount, trust_name
) VALUES (
  'main_campaign',
  4000,
  250.00,
  1000000.00,
  'Al Athariya Educational Trust'
) ON CONFLICT (key) DO UPDATE SET
  max_shares = EXCLUDED.max_shares,
  share_unit_price = EXCLUDED.share_unit_price,
  target_monthly_amount = EXCLUDED.target_monthly_amount,
  trust_name = EXCLUDED.trust_name;

-- 2. Donor Payment Instructions (Tier 2 - Development Placeholders ONLY)
-- Uses ON CONFLICT DO NOTHING so that existing or confirmed banking coordinates are never overwritten.
INSERT INTO public.payment_instructions (
  key, bank_account_name, bank_account_no, bank_ifsc, upi_id, upi_qr_url
) VALUES (
  'main_campaign',
  'Al Athariya Educational Trust (Development Placeholder)',
  '0000001234567890',
  'SBIN0001234',
  'alathariya@upi',
  'https://placehold.co/300x300/png?text=Development+UPI+QR'
) ON CONFLICT (key) DO NOTHING;

-- 3. Campaign Admin Settings (Tier 3)
INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
VALUES ('main_campaign', 48)
ON CONFLICT (key) DO UPDATE SET
  reminder_cooldown_hours = EXCLUDED.reminder_cooldown_hours;