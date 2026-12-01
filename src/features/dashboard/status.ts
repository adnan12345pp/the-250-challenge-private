// Current-month status of one donor profile (get_my_current_status) and the profile list.
import { copy, fill } from '../../content/copy';

export type PaymentStatus = 'NOT_PAID' | 'PENDING' | 'VERIFIED' | 'REJECTED';

export interface MyStatus {
  profile_id: string;
  full_name: string;
  care_of: string | null;
  is_active: boolean;
  deactivated_from_cycle: string | null;
  cycle_id: string;
  shares: number | null;
  next_shares: number | null;
  expected_amount: number | null;
  payment_status: PaymentStatus;
  can_pay: boolean;
  // stable payment reference of this profile (hint for the admin, never proof); null if the database has none
  payment_ref: string | null;
  // Why the Trust office rejected the last claim, or reversed the last verified payment. Only set while that is
  // the latest record of the month; null in every other state.
  status_reason: string | null;
  status_reason_kind: StatusReasonKind | null;
  // The oldest EARLIER month (YYYY-MM) in which this profile's claim is still waiting for the Trust office, else null.
  // Read tolerantly: a database without the field, or a value that is not a month, means no notice.
  earlier_pending_cycle: string | null;
}

export type StatusReasonKind = 'REJECTED' | 'REVERSED';

export interface ProfileSummary {
  id: string;
  full_name: string;
  care_of: string | null;
  is_active: boolean;
  deactivated_from_cycle: string | null;
}

const STATUSES: readonly string[] = ['NOT_PAID', 'PENDING', 'VERIFIED', 'REJECTED'];

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

const isString = (value: unknown): value is string => typeof value === 'string' && value !== '';
const isNullableString = (value: unknown): value is string | null => value === null || typeof value === 'string';
const isNullableNumber = (value: unknown): value is number | null =>
  value === null || (typeof value === 'number' && Number.isFinite(value));

export function parseMyStatus(data: unknown): MyStatus {
  if (!isRecord(data)) throw new Error('Unexpected response shape: status');
  const d = data;
  if (
    !isString(d.profile_id) ||
    !isString(d.full_name) ||
    !isNullableString(d.care_of) ||
    typeof d.is_active !== 'boolean' ||
    !isNullableString(d.deactivated_from_cycle) ||
    !isString(d.cycle_id) ||
    !isNullableNumber(d.shares) ||
    !isNullableNumber(d.next_shares ?? null) ||
    !isNullableNumber(d.expected_amount) ||
    typeof d.payment_status !== 'string' ||
    !STATUSES.includes(d.payment_status) ||
    typeof d.can_pay !== 'boolean' ||
    !isNullableString(d.payment_ref ?? null) ||
    !isNullableString(d.status_reason ?? null) ||
    !(d.status_reason_kind === undefined || d.status_reason_kind === null || d.status_reason_kind === 'REJECTED' || d.status_reason_kind === 'REVERSED')
  ) {
    throw new Error('Unexpected response shape: status');
  }
  // a kind without a reason (or the reverse) is treated as no reason at all
  const reason = typeof d.status_reason === 'string' && d.status_reason.trim() !== '' ? d.status_reason : null;
  const kind = reason !== null && (d.status_reason_kind === 'REJECTED' || d.status_reason_kind === 'REVERSED') ? d.status_reason_kind : null;
  return {
    profile_id: d.profile_id,
    full_name: d.full_name,
    care_of: d.care_of,
    is_active: d.is_active,
    deactivated_from_cycle: d.deactivated_from_cycle,
    cycle_id: d.cycle_id,
    shares: d.shares,
    next_shares: (d.next_shares ?? null) as number | null,
    expected_amount: d.expected_amount,
    payment_status: d.payment_status as PaymentStatus,
    can_pay: d.can_pay,
    payment_ref: (d.payment_ref ?? null) as string | null,
    status_reason: kind === null ? null : reason,
    status_reason_kind: kind,
    earlier_pending_cycle: parseEarlierPendingCycle(d.earlier_pending_cycle),
  };
}

const CYCLE_ID = /^\d{4}-(0[1-9]|1[0-2])$/;

// Tolerant on purpose (never throws): missing, null or anything that is not a YYYY-MM month is "nothing earlier".
export function parseEarlierPendingCycle(value: unknown): string | null {
  return typeof value === 'string' && CYCLE_ID.test(value) ? value : null;
}

export function parseProfiles(data: unknown): ProfileSummary[] {
  if (!Array.isArray(data)) throw new Error('Unexpected response shape: profiles');
  return data.map((row: unknown) => {
    if (
      !isRecord(row) ||
      !isString(row.id) ||
      !isString(row.full_name) ||
      !isNullableString(row.care_of) ||
      typeof row.is_active !== 'boolean' ||
      !isNullableString(row.deactivated_from_cycle)
    ) {
      throw new Error('Unexpected response shape: profiles');
    }
    return {
      id: row.id,
      full_name: row.full_name,
      care_of: row.care_of,
      is_active: row.is_active,
      deactivated_from_cycle: row.deactivated_from_cycle,
    };
  });
}

export type DashboardKind = 'deactivated' | 'verified' | 'pending' | 'rejected' | 'pay' | 'notOpen';

export interface DashboardState {
  kind: DashboardKind;
  // set while the profile is still active but a deactivation is scheduled
  scheduledFrom: string | null;
  // show the payment panel and the "Did you pay?" flow
  showPay: boolean;
}

// One decision point for what the dashboard shows for a profile this month.
export function describeState(status: MyStatus): DashboardState {
  if (!status.is_active) return { kind: 'deactivated', scheduledFrom: null, showPay: false };

  const scheduledFrom = status.deactivated_from_cycle;
  switch (status.payment_status) {
    case 'VERIFIED':
      return { kind: 'verified', scheduledFrom, showPay: false };
    case 'PENDING':
      return { kind: 'pending', scheduledFrom, showPay: false };
    case 'REJECTED':
      return status.can_pay
        ? { kind: 'rejected', scheduledFrom, showPay: true }
        : { kind: 'notOpen', scheduledFrom, showPay: false };
    case 'NOT_PAID':
      return status.can_pay
        ? { kind: 'pay', scheduledFrom, showPay: true }
        : { kind: 'notOpen', scheduledFrom, showPay: false };
  }
}

// The notice above the pay card for a claim of an EARLIER month that is still being checked, or null. It is only
// information: it never blocks paying this month and never says this month is paid. The "still need to pay" sentence is
// added only while the pay card is actually shown (not for a verified, pending, deactivated or not-yet-open month).
export function earlierPendingNotice(status: MyStatus): string | null {
  if (status.earlier_pending_cycle === null) return null;
  const earlier = fill(copy.dashboard.earlierPending, { month: formatCycleLabel(status.earlier_pending_cycle) });
  if (!describeState(status).showPay) return earlier;
  return `${earlier} ${fill(copy.dashboard.earlierPendingPay, { month: formatCycleLabel(status.cycle_id) })}`;
}

// The Settings page at one member's share card: /settings?p=<id>#shares (Settings scrolls to the card once it is drawn).
export function changeSharesPath(profileId: string): string {
  return `/settings?p=${encodeURIComponent(profileId)}#shares`;
}

// "2026-11" -> "November 2026". Anything that is not YYYY-MM is returned unchanged.
export function formatCycleLabel(cycleId: string): string {
  const match = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(cycleId);
  if (!match) return cycleId;
  const date = new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, 1));
  return new Intl.DateTimeFormat('en-IN', { month: 'long', year: 'numeric', timeZone: 'UTC' }).format(date);
}

// The requested profile if it exists, otherwise the first one, otherwise null.
export function pickProfile(profiles: readonly { id: string }[], requestedId: string | null): string | null {
  if (requestedId && profiles.some((profile) => profile.id === requestedId)) return requestedId;
  return profiles[0]?.id ?? null;
}

// One share is a fixed ₹250 a month (project rule). Used only to show the queued next-month amount.
export const SHARE_PRICE_RUPEES = 250;

export function nextMonthAmount(nextShares: number): number {
  return nextShares * SHARE_PRICE_RUPEES;
}
