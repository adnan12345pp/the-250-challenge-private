// admin-release-login Edge Function: how its answers map to screen messages. Pure functions, unit tested.
//
// The function answers { ok: true, status, released_profiles, freed_shares } or { error: <code> }:
//   401 missing_authorization / invalid_token, 403 not_admin, 400 invalid_json / invalid_profile_id,
//   404 profile_not_found, 405 method_not_allowed, 409 profile_has_no_login / pending_claim / needs_override,
//   500 release_failed / login_close_failed (the profiles ARE released, only closing the login failed) /
//   server_misconfigured. A failed network call has no status.

export type ReleaseErrorKey =
  | 'signedOut'
  | 'notAdmin'
  | 'notFound'
  | 'noLogin'
  | 'pendingClaim'
  | 'needsOverride'
  | 'closeFailed'
  | 'server'
  | 'network'
  | 'generic';

export function mapReleaseFailure(status: number | null, code: string | null): ReleaseErrorKey {
  if (status === null) return 'network';
  if (status === 401) return 'signedOut';
  if (status === 403) return 'notAdmin';
  if (status === 404) return 'notFound';
  if (status === 409) {
    if (code === 'pending_claim') return 'pendingClaim';
    if (code === 'needs_override') return 'needsOverride';
    if (code === 'profile_has_no_login') return 'noLogin';
    return 'generic';
  }
  if (status >= 500) return code === 'login_close_failed' ? 'closeFailed' : 'server';
  return 'generic';
}

export interface ReleaseResult {
  status: 'RELEASED' | 'ALREADY_RELEASED';
  releasedProfiles: number;
  freedShares: number;
}

export function parseReleaseResult(data: unknown): ReleaseResult {
  if (typeof data !== 'object' || data === null) throw new Error('Unexpected response shape: release');
  const d = data as Record<string, unknown>;
  if (d.ok !== true || (d.status !== 'RELEASED' && d.status !== 'ALREADY_RELEASED')) {
    throw new Error('Unexpected response shape: release fields');
  }
  return {
    status: d.status,
    releasedProfiles: typeof d.released_profiles === 'number' ? d.released_profiles : 0,
    freedShares: typeof d.freed_shares === 'number' ? d.freed_shares : 0,
  };
}
