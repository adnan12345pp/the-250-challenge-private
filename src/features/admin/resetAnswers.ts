// admin-reset-password Edge Function: how its answers map to screen messages. Pure functions, unit tested.
//
// The function answers { ok: true, temporary_password } or { error: <code> } with these statuses:
//   401 missing_authorization / invalid_token, 403 not_admin, 400 invalid_json / invalid_profile_id,
//   404 profile_not_found, 405 method_not_allowed, 409 profile_has_no_login, 500 lookup_failed / reset_failed /
//   server_misconfigured. A failed network call has no status.

export type ResetErrorKey = 'signedOut' | 'notAdmin' | 'notFound' | 'noLogin' | 'server' | 'network' | 'generic';

export function mapResetFailure(status: number | null, code: string | null): ResetErrorKey {
  if (status === null) return 'network';
  if (status === 401) return 'signedOut';
  if (status === 403) return 'notAdmin';
  if (status === 404) return 'notFound';
  if (status === 409) return 'noLogin';
  if (status >= 500) return 'server';
  // a known code without a usable status
  if (code === 'not_admin') return 'notAdmin';
  if (code === 'profile_not_found') return 'notFound';
  if (code === 'profile_has_no_login') return 'noLogin';
  return 'generic';
}

// The temporary password out of a 200 answer. Never logged, never stored: the caller keeps it in component state.
export function parseResetResult(data: unknown): string {
  if (typeof data !== 'object' || data === null) throw new Error('Unexpected response shape: reset');
  const d = data as Record<string, unknown>;
  if (d.ok !== true || typeof d.temporary_password !== 'string' || d.temporary_password.length < 8) {
    throw new Error('Unexpected response shape: reset fields');
  }
  return d.temporary_password;
}

// The error code of a non-2xx answer body ({ error: 'not_admin' }), or null.
export function readErrorCode(body: unknown): string | null {
  if (typeof body !== 'object' || body === null) return null;
  const code = (body as { error?: unknown }).error;
  return typeof code === 'string' ? code : null;
}
