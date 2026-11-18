// CORS for browser calls to Edge Functions. Access is controlled by the caller's JWT (and the admin
// check inside the function), not by the origin.
export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
