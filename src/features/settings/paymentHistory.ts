// The donor's own payment history (get_my_payment_history). Pure functions, unit tested.
// The answer carries no UTR, reference, note or payer, and none of them is read here.
import { copy, fill } from '../../content/copy';
import { formatDateIST } from '../admin/format';

export const HISTORY_PAGE_SIZE = 50;

export type HistoryStatus = 'PENDING' | 'VERIFIED' | 'REJECTED' | 'REVERSED';

const STATUSES: readonly string[] = ['PENDING', 'VERIFIED', 'REJECTED', 'REVERSED'];
const CYCLE_ID = /^\d{4}-(0[1-9]|1[0-2])$/;

export interface HistoryEntry {
  claim_id: string;
  profile_id: string;
  full_name: string;
  care_of: string | null;
  cycle_id: string;
  amount: number;
  status: HistoryStatus;
  verified_at: string | null;
  reason: string | null;
}

export interface PaymentHistory {
  total: number;
  // every month that has an entry for the member asked for, newest first
  months: readonly string[];
  items: readonly HistoryEntry[];
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function toAmount(value: unknown): number | null {
  const n = typeof value === 'number' ? value : typeof value === 'string' && value.trim() !== '' ? Number(value) : Number.NaN;
  return Number.isFinite(n) ? n : null;
}

// an optional text: missing, null, blank or not a string is null (never an error)
function optionalText(value: unknown): string | null {
  return typeof value === 'string' && value.trim() !== '' ? value : null;
}

// What identifies an entry must be right (otherwise the screen shows an error with Retry, never a wrong payment).
// The optional parts are read tolerantly and unknown extra keys are ignored.
function parseEntry(raw: unknown): HistoryEntry {
  if (!isRecord(raw)) throw new Error('Unexpected response shape: history entry');
  const amount = toAmount(raw.amount);
  if (
    typeof raw.claim_id !== 'string' ||
    typeof raw.profile_id !== 'string' ||
    typeof raw.full_name !== 'string' ||
    typeof raw.cycle_id !== 'string' ||
    !CYCLE_ID.test(raw.cycle_id) ||
    typeof raw.status !== 'string' ||
    !STATUSES.includes(raw.status) ||
    amount === null
  ) {
    throw new Error('Unexpected response shape: history entry fields');
  }
  return {
    claim_id: raw.claim_id,
    profile_id: raw.profile_id,
    full_name: raw.full_name,
    care_of: optionalText(raw.care_of),
    cycle_id: raw.cycle_id,
    amount,
    status: raw.status as HistoryStatus,
    verified_at: optionalText(raw.verified_at),
    reason: optionalText(raw.reason),
  };
}

export function parsePaymentHistory(data: unknown): PaymentHistory {
  if (!isRecord(data) || !Array.isArray(data.items)) throw new Error('Unexpected response shape: history');
  const total = toAmount(data.total);
  if (total === null) throw new Error('Unexpected response shape: history total');
  const months = Array.isArray(data.months) ? data.months.filter((m): m is string => typeof m === 'string' && CYCLE_ID.test(m)) : [];
  return { total, months, items: data.items.map(parseEntry) };
}

// "Show more": the next page after what is on screen; an entry that moved between pages is not shown twice
export function appendPage(shown: PaymentHistory, next: PaymentHistory): PaymentHistory {
  const seen = new Set(shown.items.map((item) => item.claim_id));
  return { total: next.total, months: next.months, items: [...shown.items, ...next.items.filter((item) => !seen.has(item.claim_id))] };
}

// The line under an entry: when it was verified, or why it was rejected or reversed. A waiting one has none.
export function entryDetail(entry: Pick<HistoryEntry, 'status' | 'verified_at' | 'reason'>): string | null {
  const text = copy.paymentHistory;
  if (entry.status === 'VERIFIED') return entry.verified_at ? fill(text.verifiedOn, { date: formatDateIST(entry.verified_at) }) : null;
  if (entry.status === 'REJECTED' || entry.status === 'REVERSED') return entry.reason ? fill(text.reason, { reason: entry.reason }) : null;
  return null;
}

const plainName = (name: string) => name.trim().replace(/\s+/g, ' ').toLowerCase();

// Names that two members of the login share: only those rows also show the "care of"
export function sharedNames(profiles: ReadonlyArray<{ full_name: string }>): ReadonlySet<string> {
  const seen = new Set<string>();
  const shared = new Set<string>();
  for (const profile of profiles) {
    const name = plainName(profile.full_name);
    if (seen.has(name)) shared.add(name);
    seen.add(name);
  }
  return shared;
}

export function entryMember(entry: Pick<HistoryEntry, 'full_name' | 'care_of'>, shared: ReadonlySet<string>): string {
  if (!entry.care_of || !shared.has(plainName(entry.full_name))) return entry.full_name;
  return `${entry.full_name} · ${fill(copy.dashboard.careOf, { name: entry.care_of })}`;
}

// ?month=2026-11 -> that month; anything else -> null (all months)
export function parseMonthChoice(value: string | null): string | null {
  return value !== null && CYCLE_ID.test(value) ? value : null;
}

// ?member=<id> -> that member when it is one of this login's; anything else -> null (all members)
export function parseMemberChoice(value: string | null, profiles: ReadonlyArray<{ id: string }>): string | null {
  return value !== null && profiles.some((profile) => profile.id === value) ? value : null;
}

// the months of the chooser: those with entries, plus the one being looked at
export function monthChoices(months: readonly string[], selected: string | null): readonly string[] {
  if (selected === null || months.includes(selected)) return months;
  return [...months, selected].sort((a, b) => (a < b ? 1 : -1));
}
