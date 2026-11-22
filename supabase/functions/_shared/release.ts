// Pure helpers of the admin-release-login Edge Function (kept apart so they can be unit tested without Deno).

export interface ReleaseFailure {
  status: number;
  error: string;
}

// release_login_core refuses with a stable HINT code; map it to the HTTP answer of the function.
export function classifyCoreError(error: { hint?: unknown; message?: unknown } | null | undefined): ReleaseFailure {
  const hint = typeof error?.hint === 'string' ? error.hint : '';
  switch (hint) {
    case 'invalid_profile_id':
      return { status: 400, error: 'invalid_profile_id' };
    case 'profile_not_found':
      return { status: 404, error: 'profile_not_found' };
    case 'profile_has_no_login':
      return { status: 409, error: 'profile_has_no_login' };
    case 'pending_claim':
      return { status: 409, error: 'pending_claim' };
    case 'needs_override':
      return { status: 409, error: 'needs_override' };
    default:
      return { status: 500, error: 'release_failed' };
  }
}

// The optional override flag of the request body: only the boolean true counts.
export function parseOverride(body: unknown): boolean {
  return typeof body === 'object' && body !== null && (body as { override?: unknown }).override === true;
}

export type CoreStatus = 'RELEASED' | 'ALREADY_RELEASED';

export interface CoreResult {
  status: CoreStatus;
  accountId: string;
  releasedProfiles: number;
  freedShares: number;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// The jsonb the core returns; null when it is not the shape we expect.
export function parseCoreResult(data: unknown): CoreResult | null {
  if (typeof data !== 'object' || data === null) return null;
  const d = data as Record<string, unknown>;
  if ((d.status !== 'RELEASED' && d.status !== 'ALREADY_RELEASED') || typeof d.account_id !== 'string' || !UUID.test(d.account_id)) {
    return null;
  }
  return {
    status: d.status,
    accountId: d.account_id,
    releasedProfiles: typeof d.released_profiles === 'number' ? d.released_profiles : 0,
    freedShares: typeof d.freed_shares === 'number' ? d.freed_shares : 0,
  };
}

// What to do with the auth user after the core ran (retry-safe): close it unless it is already closed or gone.
export function authStep(user: { deleted_at?: string | null } | null, lookupFailedBecauseMissing: boolean): 'close' | 'already_closed' {
  if (lookupFailedBecauseMissing) return 'already_closed';
  if (user && user.deleted_at) return 'already_closed';
  return 'close';
}
