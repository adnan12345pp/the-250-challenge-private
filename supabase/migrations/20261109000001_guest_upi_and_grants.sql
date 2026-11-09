-- Public UPI handoff for guests. Returns only UPI ID and QR. No bank details.
CREATE OR REPLACE FUNCTION public.get_guest_upi_info()
RETURNS TABLE (upi_id text, upi_qr_url text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p.upi_id, p.upi_qr_url
  FROM public.payment_instructions p
  WHERE p.key = 'main_campaign';
$$;

REVOKE ALL ON FUNCTION public.get_guest_upi_info() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_guest_upi_info() TO anon, authenticated;

-- Helpers: no client access needed (RPCs call them internally as definer)
REVOKE ALL ON FUNCTION public.current_cycle_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.next_cycle_id() FROM PUBLIC, anon;