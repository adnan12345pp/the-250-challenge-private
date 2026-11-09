-- Supabase default privileges grant EXECUTE on public functions directly to anon.
-- REVOKE ... FROM PUBLIC alone does not remove that grant.
REVOKE ALL ON FUNCTION public.get_payment_instructions() FROM anon;
REVOKE ALL ON FUNCTION public.update_donor_profile(uuid, text, text) FROM anon;
REVOKE ALL ON FUNCTION public.submit_payment_claim(uuid, text, text, text, text, text) FROM anon;