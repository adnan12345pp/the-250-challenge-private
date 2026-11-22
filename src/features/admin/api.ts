import { getSupabase } from '../../lib/supabase';
import { mapAdminError, parseBulkResult, type AdminErrorKey, type BulkResult } from './errors';
import { parseOverview, type Overview } from './overview';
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

// Manual fallback when the scheduled job did not start the month. Idempotent on the server.
export function initializeCycle(cycleId: string): Promise<ActionOutcome> {
  return run(() => getSupabase().rpc('initialize_cycle_commitments', { p_cycle_id: cycleId }), () => null);
}
