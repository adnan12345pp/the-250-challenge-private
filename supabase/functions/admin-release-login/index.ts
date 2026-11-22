// Admin "Release login" (server side only). Runs with the platform-provided service role key, which never reaches
// the browser. Same pattern as admin-reset-password.
//
// POST { "profile_id": "<uuid>", "override": true? }  with the admin's own session token in Authorization.
//   1. The caller must be a signed-in admin (auth.getUser + is_admin(), evaluated as the caller). 401 / 403 otherwise.
//   2. release_login_core (database, one transaction): refuses while a claim is PENDING (409 pending_claim) and
//      refuses verified payments without the override (409 needs_override); deactivates every profile of the login,
//      ends their commitments (the shares come back), detaches the profiles from the login, writes one audit row.
//   3. Then the auth user is SOFT-deleted (auth.admin.deleteUser(id, true)): the number is free again, the row and
//      its audit trail stay, and the old refresh token is gone.
// Retry-safe: if step 2 ran but step 3 failed, calling again finds the account through the core's audit row
// (ALREADY_RELEASED) and finishes step 3. A user that is already soft-deleted counts as done.
// Never logs or returns anything secret.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { authStep, classifyCoreError, parseCoreResult, parseOverride } from '../_shared/release.ts';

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
  const override = parseOverride(body);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

  // 3. The database part, in one transaction
  const { data: core, error: coreError } = await admin.rpc('release_login_core', {
    p_profile_id: profileId,
    p_override: override,
    p_actor: caller.user.id,
  });
  if (coreError) {
    const failure = classifyCoreError(coreError);
    if (failure.status === 500) console.error('admin-release-login: core failed', coreError.code ?? '');
    return json(failure.status, { error: failure.error });
  }
  const result = parseCoreResult(core);
  if (!result) return json(500, { error: 'release_failed' });

  // 4. The auth part: soft delete, unless it is already done
  const lookup = await admin.auth.admin.getUserById(result.accountId);
  const missing = Boolean(lookup.error) && /not found/i.test(lookup.error?.message ?? '');
  if (lookup.error && !missing) {
    console.error('admin-release-login: lookup failed', lookup.error.status ?? '', lookup.error.code ?? '');
    return json(500, { error: 'login_close_failed', released: true });
  }
  if (authStep(lookup.data?.user ?? null, missing) === 'close') {
    const closed = await admin.auth.admin.deleteUser(result.accountId, true);
    if (closed.error) {
      console.error('admin-release-login: soft delete failed', closed.error.status ?? '', closed.error.code ?? '');
      // the profiles are already released: say so, so the admin retries and only this step runs again
      return json(500, { error: 'login_close_failed', released: true });
    }
  }

  return json(200, {
    ok: true,
    status: result.status,
    released_profiles: result.releasedProfiles,
    freed_shares: result.freedShares,
  });
});
