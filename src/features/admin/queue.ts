// Verification queue: parsing the RPC rows and the rules around them (filters, selection, reasons).
// Pure functions only, so they are unit tested without a browser.

export const PAGE_SIZE = 25;
// A single bulk action never touches more than this many claims (the RPCs have no limit of their own).
export const MAX_BULK = 50;
export const REASON_MIN = 5;
export const REASON_MAX = 1000;

export type QueueFilter = 'PENDING' | 'VERIFIED' | 'REJECTED' | 'UNPAID' | 'ALL';
export const QUEUE_FILTERS: readonly QueueFilter[] = ['PENDING', 'VERIFIED', 'REJECTED', 'UNPAID', 'ALL'];

export type ProfileStatus = 'ACTIVE' | 'DEACTIVATION_SCHEDULED' | 'DEACTIVATED';
export type QueuePaymentStatus = 'NOT_PAID' | 'PENDING' | 'VERIFIED' | 'REJECTED' | 'REVERSED';

const PROFILE_STATUSES: readonly string[] = ['ACTIVE', 'DEACTIVATION_SCHEDULED', 'DEACTIVATED'];
const PAYMENT_STATUSES: readonly string[] = ['NOT_PAID', 'PENDING', 'VERIFIED', 'REJECTED', 'REVERSED'];

export interface QueueRow {
  profile_id: string;
  full_name: string;
  care_of: string | null;
  phone_number: string | null;
  payment_ref: string | null;
  shares: number;
  expected_amount: number;
  profile_status: ProfileStatus;
  payment_status: QueuePaymentStatus;
  claim_id: string | null;
  claimed_amount: number | null;
  reference_no: string | null;
  claim_created_at: string | null;
  claim_notes: string | null;
  // the reason of a REJECTED claim (its own column since 22 Nov; older notes are read with rejectionReason)
  rejection_reason: string | null;
  verified_payment_id: string | null;
  // other claims with the same UTR (in practice a rejected one; the database blocks live duplicates)
  utr_other_claims: number;
}

export interface QueuePage {
  rows: readonly QueueRow[];
  total: number;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

// numeric columns come back as numbers; a numeric string is accepted as well
export function toNumber(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string' && value.trim() !== '' && Number.isFinite(Number(value))) return Number(value);
  return null;
}

function nullableString(value: unknown, what: string): string | null {
  if (value === null || value === undefined) return null;
  if (typeof value !== 'string') throw new Error(`Unexpected response shape: ${what}`);
  return value;
}

function parseRow(raw: unknown): QueueRow {
  if (!isRecord(raw)) throw new Error('Unexpected response shape: queue row');
  const shares = toNumber(raw.shares);
  const expected = toNumber(raw.expected_amount);
  if (
    typeof raw.profile_id !== 'string' ||
    typeof raw.full_name !== 'string' ||
    shares === null ||
    expected === null ||
    typeof raw.profile_status !== 'string' ||
    !PROFILE_STATUSES.includes(raw.profile_status) ||
    typeof raw.payment_status !== 'string' ||
    !PAYMENT_STATUSES.includes(raw.payment_status)
  ) {
    throw new Error('Unexpected response shape: queue row fields');
  }
  return {
    profile_id: raw.profile_id,
    full_name: raw.full_name,
    care_of: nullableString(raw.care_of, 'care_of'),
    phone_number: nullableString(raw.phone_number, 'phone_number'),
    payment_ref: nullableString(raw.payment_ref, 'payment_ref'),
    shares,
    expected_amount: expected,
    profile_status: raw.profile_status as ProfileStatus,
    payment_status: raw.payment_status as QueuePaymentStatus,
    claim_id: nullableString(raw.claim_id, 'claim_id'),
    claimed_amount: toNumber(raw.claimed_amount),
    reference_no: nullableString(raw.reference_no, 'reference_no'),
    claim_created_at: nullableString(raw.claim_created_at, 'claim_created_at'),
    claim_notes: nullableString(raw.claim_notes, 'claim_notes'),
    rejection_reason: nullableString(raw.rejection_reason, 'rejection_reason'),
    verified_payment_id: nullableString(raw.verified_payment_id, 'verified_payment_id'),
    utr_other_claims: toNumber(raw.utr_other_claims) ?? 0,
  };
}

// admin_payment_queue returns an array of rows; total_count is repeated on every row.
export function parseQueue(data: unknown): QueuePage {
  if (!Array.isArray(data)) throw new Error('Unexpected response shape: queue');
  const rows = data.map(parseRow);
  const first = data[0];
  const total = isRecord(first) ? (toNumber(first.total_count) ?? rows.length) : 0;
  return { rows, total };
}

// ?status=... in the URL; anything unknown falls back to the default tab (Pending).
export function parseFilter(value: string | null): QueueFilter {
  return QUEUE_FILTERS.includes(value as QueueFilter) ? (value as QueueFilter) : 'PENDING';
}

// ALL is "no filter" for the RPC.
export function rpcStatus(filter: QueueFilter): string | null {
  return filter === 'ALL' ? null : filter;
}

// ?page=3 (1-based) -> 3; anything else -> 1
export function parsePage(value: string | null): number {
  const n = value === null ? NaN : Number.parseInt(value, 10);
  return Number.isInteger(n) && n >= 1 ? n : 1;
}

export function pageCount(total: number): number {
  return Math.max(1, Math.ceil(total / PAGE_SIZE));
}

// "26-50" of 60 -> { from: 26, to: 50 }; an empty page gives 0-0
export function pageRange(page: number, rowsOnPage: number): { from: number; to: number } {
  if (rowsOnPage <= 0) return { from: 0, to: 0 };
  const from = (page - 1) * PAGE_SIZE + 1;
  return { from, to: from + rowsOnPage - 1 };
}

// ---- Selection for bulk actions: claim id -> amount. Only PENDING rows with a claim can be selected. ----

export type Selection = ReadonlyMap<string, number>;

export function isSelectable(row: QueueRow): boolean {
  return row.payment_status === 'PENDING' && row.claim_id !== null;
}

export function claimAmount(row: QueueRow): number {
  return row.claimed_amount ?? row.expected_amount;
}

export function toggleSelection(selection: Selection, row: QueueRow): Selection {
  if (!isSelectable(row) || row.claim_id === null) return selection;
  const next = new Map(selection);
  if (next.has(row.claim_id)) {
    next.delete(row.claim_id);
  } else if (next.size < MAX_BULK) {
    next.set(row.claim_id, claimAmount(row));
  }
  return next;
}

// Every selectable row on the page, up to the bulk limit. Nothing is ever selected on its own.
export function selectAllPending(rows: readonly QueueRow[]): Selection {
  const next = new Map<string, number>();
  for (const row of rows) {
    if (next.size >= MAX_BULK) break;
    if (isSelectable(row) && row.claim_id !== null) next.set(row.claim_id, claimAmount(row));
  }
  return next;
}

export function selectionSummary(selection: Selection): { count: number; total: number } {
  let total = 0;
  for (const amount of selection.values()) total += amount;
  return { count: selection.size, total };
}

// Keep only ids that are still listed as PENDING (after a reload some may be handled already).
export function pruneSelection(selection: Selection, rows: readonly QueueRow[]): Selection {
  const live = new Set(rows.filter(isSelectable).map((row) => row.claim_id));
  const next = new Map<string, number>();
  for (const [id, amount] of selection) if (live.has(id)) next.set(id, amount);
  return next.size === selection.size ? selection : next;
}

// ---- Reasons (reject and reversal): 5 to 1000 characters, trimmed ----

export type ReasonCheck = { ok: true; value: string } | { ok: false; problem: 'short' | 'long' };

export function validateReason(text: string): ReasonCheck {
  const value = text.trim();
  if (value.length < REASON_MIN) return { ok: false, problem: 'short' };
  if (value.length > REASON_MAX) return { ok: false, problem: 'long' };
  return { ok: true, value };
}

// The reason to show for a REJECTED claim: its own column first, the notes parser as the fallback.
export function shownRejectionReason(row: Pick<QueueRow, 'rejection_reason' | 'claim_notes'>): string | null {
  const own = row.rejection_reason?.trim();
  return own ? own : rejectionReason(row.claim_notes);
}

// For a REJECTED claim. reject_payment_claim stores the reason in the claim notes: as "<notes>\nRejection: <reason>"
// when the claim had notes, and as the reason alone when it had none (the donor app sends none).
export function rejectionReason(notes: string | null): string | null {
  if (notes === null) return null;
  const match = /(?:^|\n)Rejection:\s*([\s\S]*)$/.exec(notes);
  const reason = (match ? match[1] : notes).trim();
  return reason === '' ? null : reason;
}

// What the admin types in a search box. A phone number copied as shown ("+91 98765 00012") has no spaces in the
// database, so anything made only of digits, spaces, dashes and a plus sign is sent without spaces and dashes.
export function normalizeSearch(text: string): string {
  const trimmed = text.trim();
  return /^[\d\s+-]+$/.test(trimmed) ? trimmed.replace(/[\s-]/g, '') : trimmed;
}
