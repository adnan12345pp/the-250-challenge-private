// Share-change rules for the settings screen. These mirror request_share_change (migration 20261111000001);
// the database stays the authority and its messages are mapped to friendly text below.
import { copy, fill } from '../../content/copy';
import { formatNumber, formatShares } from '../../lib/format';
import { isNetworkError } from '../auth/errors';
import { SHARE_PRICE_RUPEES, describeState, formatCycleLabel, type MyStatus } from '../dashboard/status';

export const MIN_SHARES = 1;
export const MAX_SHARES = 4000;

// "2026-11" -> "2026-12", "2026-12" -> "2027-01". Anything that is not YYYY-MM is returned unchanged.
export function nextCycleOf(cycleId: string): string {
  const match = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(cycleId);
  if (!match) return cycleId;
  const year = Number(match[1]);
  const month = Number(match[2]);
  return month === 12 ? `${year + 1}-01` : `${year}-${String(month + 1).padStart(2, '0')}`;
}

export type ShareChangeMode = 'unchanged' | 'now' | 'next' | 'cancelQueue';

export interface ShareChangePlan {
  mode: ShareChangeMode;
  target: number;
  targetAmount: number;
  currentAmount: number;
  // cycle the change takes effect in (null when nothing changes)
  effectiveCycle: string | null;
  // 'now' is impossible while this month's cycle does not exist yet (the database refuses it)
  blocked: boolean;
}

// The value the stepper starts on: a queued next-month change if there is one, else the current shares.
export function shareBaseline(status: MyStatus): number {
  return status.next_shares ?? status.shares ?? MIN_SHARES;
}

// Same decision as request_share_change: a PENDING or VERIFIED claim this month sends the change to next month,
// otherwise it applies now. Setting the current value while a change is queued clears the queue.
export function planShareChange(status: MyStatus, target: number): ShareChangePlan {
  const current = status.shares ?? MIN_SHARES;
  const base = {
    target,
    targetAmount: target * SHARE_PRICE_RUPEES,
    currentAmount: current * SHARE_PRICE_RUPEES,
  };

  if (target === current) {
    return status.next_shares === null
      ? { ...base, mode: 'unchanged', effectiveCycle: null, blocked: false }
      : { ...base, mode: 'cancelQueue', effectiveCycle: nextCycleOf(status.cycle_id), blocked: false };
  }

  if (status.payment_status === 'PENDING' || status.payment_status === 'VERIFIED') {
    return { ...base, mode: 'next', effectiveCycle: nextCycleOf(status.cycle_id), blocked: false };
  }

  return { ...base, mode: 'now', effectiveCycle: status.cycle_id, blocked: describeState(status).kind === 'notOpen' };
}

// Stepper range. min 1, max 4000. `remaining` (public stats) is only a hint for the upper end: the
// database still decides. Without it the stepper only goes down.
export function shareBounds(status: MyStatus, remaining: number | null): { min: number; max: number } {
  const baseline = shareBaseline(status);
  const current = status.shares ?? MIN_SHARES;
  if (remaining === null) return { min: MIN_SHARES, max: baseline };
  const headroom = Math.min(MAX_SHARES, current + Math.max(0, remaining));
  return { min: MIN_SHARES, max: Math.max(baseline, headroom) };
}

// Can this profile change shares at all? An inactive profile must be reactivated first (the database refuses).
export function shareChangeAllowed(status: MyStatus): boolean {
  return status.is_active && status.shares !== null;
}

export type ShareErrorKey = 'full' | 'fullNext' | 'notEnough' | 'notEnoughNext' | 'notOpen' | 'inactive' | 'network' | 'generic';

function messageOf(error: unknown): string {
  return typeof error === 'object' && error !== null && typeof (error as { message?: unknown }).message === 'string'
    ? (error as { message: string }).message
    : '';
}

// request_share_change messages -> friendly keys. The next-month variants must be tested first.
export function mapShareError(error: unknown): { key: ShareErrorKey; remaining?: number } {
  const message = messageOf(error);
  if (/already committed for next month/i.test(message)) return { key: 'fullNext' };
  if (/already committed/i.test(message)) return { key: 'full' };
  const next = /not enough shares available for next month\. remaining: (\d+)/i.exec(message);
  if (next) return { key: 'notEnoughNext', remaining: Number(next[1]) };
  const now = /not enough shares available\. remaining: (\d+)/i.exec(message);
  if (now) return { key: 'notEnough', remaining: Number(now[1]) };
  if (/not initialized yet/i.test(message)) return { key: 'notOpen' };
  if (/profile is not active/i.test(message)) return { key: 'inactive' };
  if (isNetworkError(error)) return { key: 'network' };
  return { key: 'generic' };
}

export function shareErrorText(error: { key: ShareErrorKey; remaining?: number }): string {
  const text = copy.settings.errors[error.key];
  return error.remaining === undefined ? text : fill(text, { remaining: formatNumber(error.remaining) });
}

export interface ShareChangeResult {
  status: 'APPLIED' | 'SCHEDULED' | 'NO_CHANGE';
  effective_cycle: string | null;
  shares_now: number;
  shares_next: number | null;
}

export function parseShareChangeResult(data: unknown): ShareChangeResult {
  if (typeof data !== 'object' || data === null || Array.isArray(data)) {
    throw new Error('Unexpected response shape: share change');
  }
  const d = data as Record<string, unknown>;
  const status = d.status;
  const sharesNow = d.shares_now;
  const sharesNext = d.shares_next ?? null;
  const cycle = d.effective_cycle ?? null;
  if (
    (status !== 'APPLIED' && status !== 'SCHEDULED' && status !== 'NO_CHANGE') ||
    typeof sharesNow !== 'number' ||
    !(sharesNext === null || typeof sharesNext === 'number') ||
    !(cycle === null || typeof cycle === 'string')
  ) {
    throw new Error('Unexpected response shape: share change');
  }
  return { status, effective_cycle: cycle, shares_now: sharesNow, shares_next: sharesNext };
}

// The notice shown after a successful change.
export function shareResultMessage(result: ShareChangeResult): string {
  const amount = (shares: number) => formatNumber(shares * SHARE_PRICE_RUPEES);
  if (result.status === 'APPLIED') {
    return fill(copy.settings.applied, { amount: amount(result.shares_now), shares: formatShares(result.shares_now) });
  }
  if (result.status === 'SCHEDULED' && result.shares_next !== null) {
    return fill(copy.settings.scheduled, {
      month: formatCycleLabel(result.effective_cycle ?? ''),
      amount: amount(result.shares_next),
      shares: formatShares(result.shares_next),
      current: amount(result.shares_now),
    });
  }
  if (result.status === 'SCHEDULED') return copy.settings.queueCleared;
  return copy.settings.noChange;
}

// The line under the stepper that says when the change takes effect.
export function effectiveText(plan: ShareChangePlan, status: MyStatus): string {
  switch (plan.mode) {
    case 'unchanged':
      return copy.settings.unchanged;
    case 'now':
      return plan.blocked
        ? copy.settings.errors.notOpen
        : fill(copy.settings.effectiveNow, { month: formatCycleLabel(status.cycle_id) });
    case 'next':
      return fill(copy.settings.effectiveNext, {
        month: formatCycleLabel(plan.effectiveCycle ?? ''),
        amount: formatNumber(plan.currentAmount),
      });
    case 'cancelQueue':
      return fill(copy.settings.effectiveCancel, { count: formatNumber(status.shares ?? 0) });
  }
}
