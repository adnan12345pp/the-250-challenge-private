// Admin password reset (server side only). Runs with the platform-provided service role key, which
// never reaches the browser.
//
// POST { "profile_id": "<uuid>" }  with the admin's own session token in Authorization.
//   1. The caller must be a signed-in admin (is_admin() RPC, evaluated as the caller). 401 / 403 otherwise.
//   2. Finds the login (account) that owns the donor profile.
//   3. Sets a random temporary password and marks the user (user_metadata.must_change_password = true),
//      so the app forces a password change at the next login.
//   4. Writes one audit_logs row (the password is never logged or stored).
//   5. Returns the temporary password once, with Cache-Control: no-store.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { generateTempPassword } from '../_shared/temp-password.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      Pragma: 'no-cache',
    },
  });
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' });

  const authorization = req.headers.get('Authorization');
  if (!authorization) return json(401, { error: 'missing_authorization' });

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anonKey || !serviceKey) return json(500, { error: 'server_misconfigured' });

  // 1. Who is calling, and are they an admin? Evaluated as the caller, never from the request body.
  const asCaller = createClient(url, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: caller, error: callerError } = await asCaller.auth.getUser();
  if (callerError || !caller.user) return json(401, { error: 'invalid_token' });

  const { data: isAdmin, error: adminError } = await asCaller.rpc('is_admin');
  if (adminError || isAdmin !== true) return json(403, { error: 'not_admin' });

  // 2. Input
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return json(400, { error: 'invalid_json' });
  }
  const profileId = (body as { profile_id?: unknown } | null)?.profile_id;
  if (typeof profileId !== 'string' || !UUID.test(profileId)) return json(400, { error: 'invalid_profile_id' });

  // 3. Resolve the login that owns the profile (service role)
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: profile, error: profileError } = await admin
    .from('donor_profiles')
    .select('id, account_id')
    .eq('id', profileId)
    .maybeSingle();
  if (profileError) return json(500, { error: 'lookup_failed' });
  if (!profile) return json(404, { error: 'profile_not_found' });
  if (!profile.account_id) return json(409, { error: 'profile_has_no_login' });

  // 4. Temporary password + forced change at next login
  const temporaryPassword = generateTempPassword();
  const { error: updateError } = await admin.auth.admin.updateUserById(profile.account_id, {
    password: temporaryPassword,
    user_metadata: { must_change_password: true },
  });
  if (updateError) {
    console.error('admin-reset-password: update failed', updateError.status ?? '', updateError.code ?? '');
    return json(500, { error: 'reset_failed' });
  }

  // 5. Audit (never include the password)
  const { error: auditError } = await admin.from('audit_logs').insert({
    actor_id: caller.user.id,
    action: 'ADMIN_RESET_PASSWORD',
    target_type: 'ACCOUNT',
    target_id: profile.account_id,
    details: { profile_id: profile.id },
  });
  if (auditError) console.error('admin-reset-password: audit insert failed', auditError.code ?? '');

  return json(200, { ok: true, temporary_password: temporaryPassword, audit_logged: !auditError });
});
