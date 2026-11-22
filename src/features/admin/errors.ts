// Maps the messages raised by the admin RPCs to copy keys (copy.admin.errors.<key>).
import { isNetworkError } from '../auth/errors';

export type AdminErrorKey =
  | 'alreadyHandled'
  | 'notFound'
  | 'reasonShort'
  | 'reasonLong'
  | 'notAdmin'
  | 'capacity'
  | 'network'
  | 'generic';

function messageOf(error: unknown): string {
  if (typeof error !== 'object' || error === null) return '';
  const message = (error as { message?: unknown }).message;
  return typeof message === 'string' ? message : '';
}

export function mapAdminError(error: unknown): AdminErrorKey {
  if (isNetworkError(error)) return 'network';
  const message = messageOf(error);
  if (/unauthorized/i.test(message)) return 'notAdmin';
  // someone else (or another tab) already verified, rejected or reversed it
  if (/cannot be (verified|rejected) because status is|already been reversed/i.test(message)) return 'alreadyHandled';
  if (/reason exceeds maximum/i.test(message)) return 'reasonLong';
  if (/reason is required/i.test(message)) return 'reasonShort';
  if (/capacity violation/i.test(message)) return 'capacity';
  if (/not found/i.test(message)) return 'notFound';
  return 'generic';
}

export interface BulkResult {
  requested: number;
  succeeded: number;
  skipped: number;
  skippedIds: readonly string[];
}

// bulk_verify_claims / bulk_reject_claims: { requested, succeeded, skipped, skipped_ids }
export function parseBulkResult(data: unknown): BulkResult {
  if (typeof data !== 'object' || data === null) throw new Error('Unexpected response shape: bulk result');
  const d = data as Record<string, unknown>;
  const ids = d.skipped_ids;
  if (
    typeof d.requested !== 'number' ||
    typeof d.succeeded !== 'number' ||
    typeof d.skipped !== 'number' ||
    !Array.isArray(ids) ||
    !ids.every((id) => typeof id === 'string')
  ) {
    throw new Error('Unexpected response shape: bulk result fields');
  }
  return { requested: d.requested, succeeded: d.succeeded, skipped: d.skipped, skippedIds: ids as string[] };
}
