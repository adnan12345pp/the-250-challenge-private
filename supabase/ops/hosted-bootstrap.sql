-- ==============================================================================
-- OPS: one-time bootstrap of the rows the app needs on a HOSTED Supabase project. Run once, by hand.
-- ==============================================================================
-- Why: these three rows are created only by supabase/seed.sql, which `supabase db push` does NOT run, and the
-- seed holds development placeholders that must never reach production. Without the lock row, lock_campaign()
-- raises "lock row missing" and registration, share changes and cycle initialization all fail.
--
-- Run in the Supabase SQL editor (role postgres), AFTER the migrations are pushed:
--   1. Replace REPLACE_WITH_REAL_UPI_ID below with the Trust's real UPI ID. The script refuses to run until
--      you do, so a placeholder can never be served to users.
--   2. Run the whole file once. It is idempotent: ON CONFLICT DO NOTHING, nothing existing is overwritten.
--   3. To CHANGE an existing UPI ID later (this script will not):
--        update public.payment_instructions set upi_id = 'new@bank' where key = 'main_campaign';
--
-- Bank columns are NOT NULL in the table but are never shown or used by the app (UPI only), so they get the
-- text 'NOT USED'. Never put real bank details here.
-- ==============================================================================

DO $$
DECLARE
  v_upi_id text := 'REPLACE_WITH_REAL_UPI_ID';   -- <<< EDIT THIS: the real UPI ID, e.g. name@bank
BEGIN
  IF v_upi_id IS NULL OR v_upi_id = 'REPLACE_WITH_REAL_UPI_ID' OR v_upi_id !~ '^[A-Za-z0-9._-]{2,}@[A-Za-z0-9.-]{2,}$' THEN
    RAISE EXCEPTION 'Edit v_upi_id in hosted-bootstrap.sql: it must be the real UPI ID (name@bank), not the placeholder.';
  END IF;

  -- 1. Public campaign configuration
  INSERT INTO public.campaign_info (key, max_shares, share_unit_price, target_monthly_amount, trust_name)
  VALUES ('main_campaign', 4000, 250.00, 1000000.00, 'Al Athariya Educational Trust')
  ON CONFLICT (key) DO NOTHING;

  -- 2. Payment instructions: UPI only. upi_qr_url is required by the table and by the app's response parser
  --    but is not displayed (the QR is generated in the browser), so it gets a fixed non-empty text.
  INSERT INTO public.payment_instructions (key, bank_account_name, bank_account_no, bank_ifsc, upi_id, upi_qr_url)
  VALUES ('main_campaign', 'NOT USED', 'NOT USED', 'NOT USED', v_upi_id, 'https://not-used.invalid/qr')
  ON CONFLICT (key) DO NOTHING;

  -- 3. Admin settings row: also the global lock row used by lock_campaign()
  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48)
  ON CONFLICT (key) DO NOTHING;
END;
$$;

-- Check (expect one row each; upi_id must be the real one):
SELECT 'campaign_info' AS tbl, count(*) FROM public.campaign_info WHERE key = 'main_campaign'
UNION ALL SELECT 'campaign_admin_settings', count(*) FROM public.campaign_admin_settings WHERE key = 'main_campaign'
UNION ALL SELECT 'payment_instructions', count(*) FROM public.payment_instructions WHERE key = 'main_campaign';
SELECT upi_id FROM public.payment_instructions WHERE key = 'main_campaign';
