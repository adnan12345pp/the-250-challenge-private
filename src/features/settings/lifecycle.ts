// Deactivate / reactivate: which section the settings screen shows, the confirm text, and error mapping.
// The rules are the database's (deactivate_donor_profile, reactivate_donor_profile):
//   PENDING claim this month        -> deactivation is blocked
//   VERIFIED this month             -> stops from next month
//   otherwise (unpaid or rejected)  -> stops now
//   scheduled deactivation          -> can be cancelled
//   deactivated                     -> reactivate (this month, capacity checked)
import { copy, fill } from '../../content/copy';
import { formatNumber, formatShares } from '../../lib/format';
import { isNetworkError } from '../auth/errors';
import { SHARE_PRICE_RUPEES, formatCycleLabel, type MyStatus } from '../dashboard/status';
import { nextCycleOf } from './shares';

export type LifecycleKind = 'blockedPending' | 'deactivateNow' | 'deactivateNext' | 'scheduled' | 'inactive';

export function describeLifecycle(status: MyStatus): LifecycleKind {
  if (!status.is_active) return 'inactive';
  if (status.deactivated_from_cycle) return 'scheduled';
  if (status.payment_status === 'PENDING') return 'blockedPending';
  if (status.payment_status === 'VERIFIED') return 'deactivateNext';
  return 'deactivateNow';
}

// The text in the confirm panel for the action about to be taken.
export function confirmText(status: MyStatus, kind: 'deactivateNow' | 'deactivateNext' | 'inactive'): string {
  const month = formatCycleLabel(status.cycle_id);
  if (kind === 'deactivateNext') return fill(copy.lifecycle.confirmNext, { month, next: formatCycleLabel(nextCycleOf(status.cycle_id)) });
  if (kind === 'deactivateNow') return fill(copy.lifecycle.confirmNow, { shares: formatShares(status.shares ?? 0) });
  const shares = status.shares ?? 0;
  return fill(copy.lifecycle.confirmReactivate, {
    month,
    amount: formatNumber(shares * SHARE_PRICE_RUPEES),
    shares: formatShares(shares),
  });
}

export type LifecycleErrorKey =
  | 'pendingClaim'
  | 'alreadyInactive'
  | 'alreadyScheduled'
  | 'alreadyActive'
  | 'notEnough'
  | 'notEnoughNext'
  | 'noCommitment'
  | 'network'
  | 'generic';

export interface LifecycleError {
  key: LifecycleErrorKey;
  needed?: number;
  remaining?: number;
}

function messageOf(error: unknown): string {
  return typeof error === 'object' && error !== null && typeof (error as { message?: unknown }).message === 'string'
    ? (error as { message: string }).message
    : '';
}

// Messages of deactivate_donor_profile and reactivate_donor_profile. The next-month variant is tested first.
export function mapLifecycleError(error: unknown): LifecycleError {
  const message = messageOf(error);
  if (/deactivation blocked/i.test(message)) return { key: 'pendingClaim' };
  if (/already deactivated/i.test(message)) return { key: 'alreadyInactive' };
  if (/deactivation is already scheduled/i.test(message)) return { key: 'alreadyScheduled' };
  if (/already active/i.test(message)) return { key: 'alreadyActive' };
  if (/no commitment found/i.test(message)) return { key: 'noCommitment' };
  const next = /not enough shares available for next month\. remaining: (\d+)/i.exec(message);
  if (next) return { key: 'notEnoughNext', remaining: Number(next[1]) };
  const now = /not enough shares available to reactivate\. needed: (\d+), remaining: (\d+)/i.exec(message);
  if (now) return { key: 'notEnough', needed: Number(now[1]), remaining: Number(now[2]) };
  if (isNetworkError(error)) return { key: 'network' };
  return { key: 'generic' };
}

export function lifecycleErrorText(error: LifecycleError): string {
  return fill(copy.lifecycle.errors[error.key], {
    needed: error.needed === undefined ? '' : formatNumber(error.needed),
    remaining: error.remaining === undefined ? '' : formatNumber(error.remaining),
  });
}

export interface LifecycleResult {
  status: 'DEACTIVATED' | 'SCHEDULED' | 'REACTIVATED' | 'SCHEDULED_DEACTIVATION_CANCELLED';
  effective_cycle: string | null;
}

export function parseLifecycleResult(data: unknown): LifecycleResult {
  if (typeof data !== 'object' || data === null || Array.isArray(data)) {
    throw new Error('Unexpected response shape: lifecycle');
  }
  const d = data as Record<string, unknown>;
  const status = d.status;
  const cycle = d.effective_cycle ?? null;
  if (
    (status !== 'DEACTIVATED' && status !== 'SCHEDULED' && status !== 'REACTIVATED' && status !== 'SCHEDULED_DEACTIVATION_CANCELLED') ||
    !(cycle === null || typeof cycle === 'string')
  ) {
    throw new Error('Unexpected response shape: lifecycle');
  }
  return { status, effective_cycle: cycle };
}

// The notice shown after a successful deactivate or reactivate.
export function lifecycleResultMessage(result: LifecycleResult): string {
  const month = formatCycleLabel(result.effective_cycle ?? '');
  switch (result.status) {
    case 'DEACTIVATED':
      return copy.lifecycle.deactivatedNow;
    case 'SCHEDULED':
      return fill(copy.lifecycle.deactivatedNext, { month });
    case 'REACTIVATED':
      return fill(copy.lifecycle.reactivated, { month });
    case 'SCHEDULED_DEACTIVATION_CANCELLED':
      return copy.lifecycle.scheduledCancelled;
  }
}
