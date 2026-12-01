// Payment history (admin_claim_history): every claim of every month. Pure functions, unit tested.
import { shownRejectionReason, toNumber } from './queue';

export type HistoryFilter = 'ALL' | 'PENDING' | 'VERIFIED' | 'REJECTED' | 'REVERSED';
export const HISTORY_FILTERS: readonly HistoryFilter[] = ['ALL', 'PENDING', 'VERIFIED', 'REJECTED', 'REVERSED'];

export type ClaimStatus = 'PENDING' | 'VERIFIED' | 'REJECTED' | 'REVERSED';
const CLAIM_STATUSES: readonly string[] = ['PENDING', 'VERIFIED', 'REJECTED', 'REVERSED'];

export interface HistoryRow {
  claim_id: string;
  profile_id: string;
  full_name: string;
  care_of: string | null;
  phone_number: string | null;
  payment_ref: string | null;
  cycle_id: string;
  claimed_amount: number;
  reference_no: string | null;
  status: ClaimStatus;
  claim_created_at: string;
  notes: string | null;
  rejection_reason: string | null;
  // set only while the payment is verified and not reversed
  verified_payment_id: string | null;
  verified_at: string | null;
  reversal_reason: string | null;
}

export interface HistoryPage {
  rows: readonly HistoryRow[];
  total: number;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function nullableString(value: unknown, what: string): string | null {
  if (value === null || value === undefined) return null;
  if (typeof value !== 'string') throw new Error(`Unexpected response shape: ${what}`);
  return value;
}

function parseRow(raw: unknown): HistoryRow {
  if (!isRecord(raw)) throw new Error('Unexpected response shape: history row');
  const amount = toNumber(raw.claimed_amount);
  if (
    typeof raw.claim_id !== 'string' ||
    typeof raw.profile_id !== 'string' ||
    typeof raw.full_name !== 'string' ||
    typeof raw.cycle_id !== 'string' ||
    amount === null ||
    typeof raw.status !== 'string' ||
    !CLAIM_STATUSES.includes(raw.status) ||
    typeof raw.claim_created_at !== 'string'
  ) {
    throw new Error('Unexpected response shape: history row fields');
  }
  return {
    claim_id: raw.claim_id,
    profile_id: raw.profile_id,
    full_name: raw.full_name,
    care_of: nullableString(raw.care_of, 'care_of'),
    phone_number: nullableString(raw.phone_number, 'phone_number'),
    payment_ref: nullableString(raw.payment_ref, 'payment_ref'),
    cycle_id: raw.cycle_id,
    claimed_amount: amount,
    reference_no: nullableString(raw.reference_no, 'reference_no'),
    status: raw.status as ClaimStatus,
    claim_created_at: raw.claim_created_at,
    notes: nullableString(raw.notes, 'notes'),
    rejection_reason: nullableString(raw.rejection_reason, 'rejection_reason'),
    verified_payment_id: nullableString(raw.verified_payment_id, 'verified_payment_id'),
    verified_at: nullableString(raw.verified_at, 'verified_at'),
    reversal_reason: nullableString(raw.reversal_reason, 'reversal_reason'),
  };
}

export function parseHistory(data: unknown): HistoryPage {
  if (!Array.isArray(data)) throw new Error('Unexpected response shape: history');
  const rows = data.map(parseRow);
  const first = data[0];
  const total = isRecord(first) ? (toNumber(first.total_count) ?? rows.length) : 0;
  return { rows, total };
}

export function parseHistoryFilter(value: string | null): HistoryFilter {
  return HISTORY_FILTERS.includes(value as HistoryFilter) ? (value as HistoryFilter) : 'ALL';
}

export function historyRpcStatus(filter: HistoryFilter): string | null {
  return filter === 'ALL' ? null : filter;
}

// ?month=2026-11 -> the month; anything else (or a blank) -> null (all months)
export function parseMonthParam(value: string | null): string | null {
  return value !== null && /^\d{4}-(0[1-9]|1[0-2])$/.test(value) ? value : null;
}

// The month the History page shows. ?month=all -> every month (null); ?month=2026-11 -> that month; no month in the
// address -> the current month (so the admin sees this month's payments at once), except when one profile is opened
// from "View history", which shows all of its months.
export const ALL_MONTHS = 'all';
export function resolveMonth(value: string | null, current: string, profileId: string | null): string | null {
  if (value === ALL_MONTHS) return null;
  const month = parseMonthParam(value);
  if (month !== null) return month;
  return profileId === null ? current : null;
}

// ?profile=<uuid> (from "View history" on a profile) -> the id; anything else -> null
export function parseProfileParam(value: string | null): string | null {
  return value !== null && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value) ? value : null;
}

const monthParts = new Intl.DateTimeFormat('en-CA', { year: 'numeric', month: '2-digit', timeZone: 'Asia/Kolkata' });

// The cycle id of "now" on the Trust's clock (Asia/Kolkata): "2026-11". Only used to warn about older months;
// the database decides everything else.
export function currentCycleIST(now: Date = new Date()): string {
  const parts = monthParts.formatToParts(now);
  const year = parts.find((p) => p.type === 'year')?.value ?? '';
  const month = parts.find((p) => p.type === 'month')?.value ?? '';
  return `${year}-${month}`;
}

// Reversing a payment of an earlier month needs an extra warning.
export function isPreviousMonth(cycleId: string, current: string): boolean {
  return cycleId < current;
}

// The reason to show on a history row: why it was rejected, or why the verified payment was reversed.
export function historyReason(row: HistoryRow): string | null {
  if (row.status === 'REJECTED') return shownRejectionReason({ rejection_reason: row.rejection_reason, claim_notes: row.notes });
  if (row.status === 'REVERSED') {
    const reason = row.reversal_reason?.trim();
    return reason ? reason : null;
  }
  return null;
}
