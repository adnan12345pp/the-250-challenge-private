import { getSupabase } from '../../lib/supabase';
import { isNetworkError } from '../auth/errors';
import { mapAdminError, parseBulkResult, type AdminErrorKey, type BulkResult } from './errors';
import { historyRpcStatus, parseHistory, type HistoryFilter, type HistoryPage } from './history';
import { parseOverview, type Overview } from './overview';
import { directoryRpcStatus, parseDirectory, type DirectoryFilter, type DirectoryPage } from './profiles';
import { mapResetFailure, parseResetResult, readErrorCode, type ResetErrorKey } from './resetAnswers';
import { PAGE_SIZE, normalizeSearch, parseQueue, rpcStatus, type QueueFilter, type QueuePage } from './queue';

// Reads throw (the screen shows a generic error with Retry); writes return a result and never throw.

export async function getOverview(): Promise<Overview> {
  const { data, error } = await getSupabase().rpc('admin_cycle_overview');
  if (error) throw new Error(error.message);
  return parseOverview(data);
}

export interface QueueParams {
  filter: QueueFilter;
  search: string;
  includeInactive: boolean;
  page: number;
}

export async function getQueue(params: QueueParams): Promise<QueuePage> {
  const { data, error } = await getSupabase().rpc('admin_payment_queue', {
    p_status: rpcStatus(params.filter),
    p_search: normalizeSearch(params.search) === '' ? null : normalizeSearch(params.search),
    p_include_inactive: params.includeInactive,
    p_limit: PAGE_SIZE,
    p_offset: (params.page - 1) * PAGE_SIZE,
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

async function resetFailureKey(error: unknown): Promise<ResetErrorKey> {
  if (typeof error !== 'object' || error === null) return 'generic';
  const e = error as { name?: unknown; context?: unknown };
  // FunctionsHttpError: the answer of the function is in `context` (a Response)
  if (typeof Response !== 'undefined' && e.context instanceof Response) {
    let code: string | null = null;
    try {
      code = readErrorCode(await e.context.json());
    } catch {
      code = null;
    }
    return mapResetFailure(e.context.status, code);
  }
  if (e.name === 'FunctionsFetchError') return 'network';
  if (e.name === 'FunctionsRelayError') return 'server';
  return isNetworkError(error) ? 'network' : 'generic';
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

// Manual fallback when the scheduled job did not start the month. Idempotent on the server.
export function initializeCycle(cycleId: string): Promise<ActionOutcome> {
  return run(() => getSupabase().rpc('initialize_cycle_commitments', { p_cycle_id: cycleId }), () => null);
}
