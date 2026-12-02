import { getSupabase } from '../../lib/supabase';
import { isNetworkError } from '../auth/errors';
import { mapAdminError, parseBulkResult, type AdminErrorKey, type BulkResult } from './errors';
import { EARLIER_PENDING_LIMIT, readEarlierPending, type EarlierPending } from './earlierPending';
import { historyRpcStatus, parseHistory, type HistoryFilter, type HistoryPage } from './history';
import { parseImpact, type LoginImpact } from './impact';
import { mapReleaseFailure, parseReleaseResult, type ReleaseErrorKey, type ReleaseResult } from './releaseAnswers';
import { parseOverview, type Overview } from './overview';
import { directoryRpcStatus, parseDirectory, type DirectoryFilter, type DirectoryPage } from './profiles';
import { mapResetFailure, parseResetResult, readErrorCode, type ResetErrorKey } from './resetAnswers';
import { PAGE_SIZE, normalizeSearch, parseQueue, rpcStatus, type QueueFilter, type QueuePage } from './queue';

// Reads throw (the screen shows a generic error with Retry); writes return a result and never throw.

// month null = the current month. The parameter is only sent for an earlier month.
export async function getOverview(month: string | null = null): Promise<Overview> {
  const { data, error } = await getSupabase().rpc('admin_cycle_overview', month === null ? {} : { p_cycle_id: month });
  if (error) throw new Error(error.message);
  return parseOverview(data);
}

export interface QueueParams {
  filter: QueueFilter;
  search: string;
  includeInactive: boolean;
  page: number;
  // null = the current month; otherwise an earlier month, "YYYY-MM"
  month: string | null;
}

export async function getQueue(params: QueueParams): Promise<QueuePage> {
  const { data, error } = await getSupabase().rpc('admin_payment_queue', {
    p_status: rpcStatus(params.filter),
    p_search: normalizeSearch(params.search) === '' ? null : normalizeSearch(params.search),
    p_include_inactive: params.includeInactive,
    p_limit: PAGE_SIZE,
    p_offset: (params.page - 1) * PAGE_SIZE,
    // sent only for an earlier month, so the current month keeps working on a database without the parameter
    ...(params.month === null ? {} : { p_cycle_id: params.month }),
  });
  if (error) throw new Error(error.message);
  return parseQueue(data);
}

export type ActionOutcome<T = null> = { ok: true; data: T } | { ok: false; key: AdminErrorKey };

async function run<T>(call: () => PromiseLike<{ data: unknown; error: { message: string } | null }>, read: (data: unknown) => T): Promise<ActionOutcome<T>> {
  try {
    const { data, error } = await call();
    if (error) return { ok: false, key: mapAdminError(error) };
    return { ok: true, data: read(data) };
  } catch (error) {
    return { ok: false, key: mapAdminError(error) };
  }
}

// verify_payment_claim: the admin has compared the claim with the account statement. Nothing here is automatic.
export function verifyClaim(claimId: string): Promise<ActionOutcome> {
  return run(() => getSupabase().rpc('verify_payment_claim', { p_claim_id: claimId, p_notes: null }), () => null);
}

// The reason is copied into the donor's notification by the RPC.
export function rejectClaim(claimId: string, reason: string): Promise<ActionOutcome> {
  return run(() => getSupabase().rpc('reject_payment_claim', { p_claim_id: claimId, p_reason: reason }), () => null);
}

export function reverseVerifiedPayment(verifiedPaymentId: string, reason: string): Promise<ActionOutcome> {
  return run(
    () => getSupabase().rpc('reverse_verified_payment', { p_verified_payment_id: verifiedPaymentId, p_reason: reason }),
    () => null,
  );
}

export function bulkVerify(claimIds: readonly string[]): Promise<ActionOutcome<BulkResult>> {
  return run(() => getSupabase().rpc('bulk_verify_claims', { p_claim_ids: [...claimIds], p_notes: null }), parseBulkResult);
}

export function bulkReject(claimIds: readonly string[], reason: string): Promise<ActionOutcome<BulkResult>> {
  return run(() => getSupabase().rpc('bulk_reject_claims', { p_claim_ids: [...claimIds], p_reason: reason }), parseBulkResult);
}

export interface DirectoryParams {
  filter: DirectoryFilter;
  search: string;
  page: number;
}

export async function getDirectory(params: DirectoryParams): Promise<DirectoryPage> {
  const search = normalizeSearch(params.search);
  const { data, error } = await getSupabase().rpc('admin_profile_directory', {
    p_search: search === '' ? null : search,
    p_status: directoryRpcStatus(params.filter),
    p_limit: PAGE_SIZE,
    p_offset: (params.page - 1) * PAGE_SIZE,
  });
  if (error) throw new Error(error.message);
  return parseDirectory(data);
}

// PENDING claims of earlier months (they are not in the current-month queue). Read only; a failure just hides the banner.
export async function getEarlierPending(current: string): Promise<EarlierPending> {
  const { data, error } = await getSupabase().rpc('admin_claim_history', {
    p_profile_id: null,
    p_cycle_id: null,
    p_status: 'PENDING',
    p_search: null,
    p_limit: EARLIER_PENDING_LIMIT,
    p_offset: 0,
  });
  if (error) throw new Error(error.message);
  return readEarlierPending(data, current);
}

export interface HistoryParams {
  profileId: string | null;
  month: string | null;
  filter: HistoryFilter;
  search: string;
  page: number;
}

export async function getHistory(params: HistoryParams): Promise<HistoryPage> {
  const search = normalizeSearch(params.search);
  const { data, error } = await getSupabase().rpc('admin_claim_history', {
    p_profile_id: params.profileId,
    p_cycle_id: params.month,
    p_status: historyRpcStatus(params.filter),
    p_search: search === '' ? null : search,
    p_limit: PAGE_SIZE,
    p_offset: (params.page - 1) * PAGE_SIZE,
  });
  if (error) throw new Error(error.message);
  return parseHistory(data);
}

export type ResetOutcome = { ok: true; password: string } | { ok: false; key: ResetErrorKey };

// What went wrong when an Edge Function call failed: the HTTP status and the error code of its answer.
// status null = no answer at all (network); 0 = something unexpected (shown as a generic error).
async function functionFailure(error: unknown): Promise<{ status: number | null; code: string | null }> {
  if (typeof error !== 'object' || error === null) return { status: 0, code: null };
  const e = error as { name?: unknown; context?: unknown };
  // FunctionsHttpError: the answer of the function is in `context` (a Response)
  if (typeof Response !== 'undefined' && e.context instanceof Response) {
    let code: string | null = null;
    try {
      code = readErrorCode(await e.context.json());
    } catch {
      code = null;
    }
    return { status: e.context.status, code };
  }
  if (e.name === 'FunctionsFetchError') return { status: null, code: null };
  if (e.name === 'FunctionsRelayError') return { status: 502, code: null };
  return { status: isNetworkError(error) ? null : 0, code: null };
}

async function resetFailureKey(error: unknown): Promise<ResetErrorKey> {
  const failure = await functionFailure(error);
  return mapResetFailure(failure.status, failure.code);
}

// Sets a temporary password for the login of a profile (service role, on the server). The password is returned
// to the caller once and goes nowhere else: it is not logged, stored or put in a URL, here or in the audit row.
export async function resetPassword(profileId: string): Promise<ResetOutcome> {
  try {
    const { data, error } = await getSupabase().functions.invoke('admin-reset-password', { body: { profile_id: profileId } });
    if (error) return { ok: false, key: await resetFailureKey(error) };
    return { ok: true, password: parseResetResult(data) };
  } catch (error) {
    return { ok: false, key: await resetFailureKey(error) };
  }
}

// What releasing the login of a profile would touch (read only). Throws like the other reads.
export async function getLoginImpact(profileId: string): Promise<LoginImpact> {
  const { data, error } = await getSupabase().rpc('admin_login_impact', { p_profile_id: profileId });
  if (error) throw new Error(error.message);
  return parseImpact(data);
}

export type ReleaseOutcome = ({ ok: true } & ReleaseResult) | { ok: false; key: ReleaseErrorKey };

// Releases the login of a profile: the database part first, then the auth user is soft-deleted (both on the server).
// Safe to repeat: after "closeFailed" the same call finishes the auth step. `override` is for verified payments only.
export async function releaseLogin(profileId: string, override: boolean): Promise<ReleaseOutcome> {
  try {
    const { data, error } = await getSupabase().functions.invoke('admin-release-login', {
      body: { profile_id: profileId, override },
    });
    if (error) {
      const failure = await functionFailure(error);
      return { ok: false, key: mapReleaseFailure(failure.status, failure.code) };
    }
    return { ok: true, ...parseReleaseResult(data) };
  } catch (error) {
    const failure = await functionFailure(error);
    return { ok: false, key: mapReleaseFailure(failure.status, failure.code) };
  }
}

// Manual fallback when the scheduled job did not start the month. Idempotent on the server.
export function initializeCycle(cycleId: string): Promise<ActionOutcome> {
  return run(() => getSupabase().rpc('initialize_cycle_commitments', { p_cycle_id: cycleId }), () => null);
}
