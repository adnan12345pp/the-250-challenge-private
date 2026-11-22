import { describe, expect, it } from 'vitest';
import {
  MAX_BULK,
  PAGE_SIZE,
  pageCount,
  normalizeSearch,
  pageRange,
  parseFilter,
  parsePage,
  parseQueue,
  pruneSelection,
  rejectionReason,
  rpcStatus,
  selectAllPending,
  selectionSummary,
  shownRejectionReason,
  toggleSelection,
  validateReason,
  type QueueRow,
} from './queue';

function raw(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    profile_id: '11111111-1111-4111-8111-111111111111',
    full_name: 'Amina Khan',
    care_of: 'Mr Hameed',
    phone_number: '+919876540001',
    payment_ref: 'K7M4XQ',
    shares: 2,
    expected_amount: 500,
    profile_status: 'ACTIVE',
    payment_status: 'PENDING',
    claim_id: 'c0000000-0000-4000-8000-000000000001',
    claimed_amount: 500,
    reference_no: '111111111111',
    claim_created_at: '2026-11-21T10:10:00+00:00',
    claim_notes: null,
    rejection_reason: null,
    verified_payment_id: null,
    utr_other_claims: 0,
    total_count: 1,
    ...overrides,
  };
}

function row(overrides: Record<string, unknown> = {}): QueueRow {
  return parseQueue([raw(overrides)]).rows[0];
}

describe('parseQueue', () => {
  it('parses rows and takes the total from total_count', () => {
    const page = parseQueue([raw({ total_count: 60 }), raw({ claim_id: 'c2', total_count: 60 })]);
    expect(page.rows).toHaveLength(2);
    expect(page.total).toBe(60);
    expect(page.rows[0].full_name).toBe('Amina Khan');
    expect(page.rows[0].expected_amount).toBe(500);
  });

  it('accepts an empty page, nulls for an unpaid profile, and numeric strings', () => {
    expect(parseQueue([])).toEqual({ rows: [], total: 0 });
    const unpaid = row({
      payment_status: 'NOT_PAID',
      claim_id: null,
      claimed_amount: null,
      reference_no: null,
      claim_created_at: null,
      phone_number: null,
      payment_ref: null,
      expected_amount: '250.00',
    });
    expect(unpaid.claim_id).toBeNull();
    expect(unpaid.expected_amount).toBe(250);
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseQueue(null)).toThrow();
    expect(() => parseQueue({})).toThrow();
    expect(() => parseQueue([null])).toThrow();
    expect(() => parseQueue([raw({ payment_status: 'WHAT' })])).toThrow();
    expect(() => parseQueue([raw({ profile_status: 'GONE' })])).toThrow();
    expect(() => parseQueue([raw({ shares: 'many' })])).toThrow();
    expect(() => parseQueue([raw({ care_of: 5 })])).toThrow();
  });

  it('knows the reversed state and the duplicate-UTR count', () => {
    const reversed = row({ payment_status: 'REVERSED', utr_other_claims: 1 });
    expect(reversed.payment_status).toBe('REVERSED');
    expect(reversed.utr_other_claims).toBe(1);
  });
});

describe('filters and paging', () => {
  it('defaults to Pending and ignores unknown values', () => {
    expect(parseFilter(null)).toBe('PENDING');
    expect(parseFilter('nonsense')).toBe('PENDING');
    expect(parseFilter('UNPAID')).toBe('UNPAID');
    expect(parseFilter('ALL')).toBe('ALL');
  });

  it('sends no status to the RPC for All', () => {
    expect(rpcStatus('ALL')).toBeNull();
    expect(rpcStatus('PENDING')).toBe('PENDING');
  });

  it('reads the page number safely', () => {
    expect(parsePage(null)).toBe(1);
    expect(parsePage('0')).toBe(1);
    expect(parsePage('-2')).toBe(1);
    expect(parsePage('abc')).toBe(1);
    expect(parsePage('3')).toBe(3);
  });

  it('counts pages and the shown range', () => {
    expect(pageCount(0)).toBe(1);
    expect(pageCount(PAGE_SIZE)).toBe(1);
    expect(pageCount(PAGE_SIZE + 1)).toBe(2);
    expect(pageRange(1, 25)).toEqual({ from: 1, to: 25 });
    expect(pageRange(2, 10)).toEqual({ from: 26, to: 35 });
    expect(pageRange(1, 0)).toEqual({ from: 0, to: 0 });
  });
});

describe('bulk selection', () => {
  const pending = row();
  const verified = row({ payment_status: 'VERIFIED', claim_id: 'c-v', verified_payment_id: 'vp' });
  const unpaid = row({ payment_status: 'NOT_PAID', claim_id: null, claimed_amount: null });

  it('selects only pending rows that have a claim', () => {
    expect(toggleSelection(new Map(), verified).size).toBe(0);
    expect(toggleSelection(new Map(), unpaid).size).toBe(0);
    const sel = toggleSelection(new Map(), pending);
    expect(sel.size).toBe(1);
    expect(toggleSelection(sel, pending).size).toBe(0);
  });

  it('sums the claimed amounts', () => {
    const a = row({ claim_id: 'c1', claimed_amount: 500 });
    const b = row({ claim_id: 'c2', claimed_amount: 250 });
    const sel = toggleSelection(toggleSelection(new Map(), a), b);
    expect(selectionSummary(sel)).toEqual({ count: 2, total: 750 });
    expect(selectionSummary(new Map())).toEqual({ count: 0, total: 0 });
  });

  it('falls back to the expected amount when no claimed amount is known', () => {
    const r = row({ claim_id: 'c9', claimed_amount: null, expected_amount: 750 });
    expect(selectionSummary(toggleSelection(new Map(), r)).total).toBe(750);
  });

  it('never goes over the bulk limit, by hand or with select all', () => {
    const many = Array.from({ length: MAX_BULK + 20 }, (_, i) => row({ claim_id: `c${i}` }));
    expect(selectAllPending(many).size).toBe(MAX_BULK);
    let sel = selectAllPending(many);
    sel = toggleSelection(sel, many[MAX_BULK + 5]);
    expect(sel.size).toBe(MAX_BULK);
  });

  it('select all skips rows that are not pending', () => {
    expect(selectAllPending([pending, verified, unpaid]).size).toBe(1);
  });

  it('drops ids that are no longer pending after a reload', () => {
    const a = row({ claim_id: 'c1' });
    const b = row({ claim_id: 'c2' });
    const sel = selectAllPending([a, b]);
    const after = pruneSelection(sel, [a, row({ claim_id: 'c2', payment_status: 'VERIFIED' })]);
    expect([...after.keys()]).toEqual(['c1']);
    // nothing to drop: the same object comes back
    expect(pruneSelection(sel, [a, b])).toBe(sel);
  });
});

describe('validateReason', () => {
  it('needs 5 to 1000 characters after trimming', () => {
    expect(validateReason('    ')).toEqual({ ok: false, problem: 'short' });
    expect(validateReason('abcd')).toEqual({ ok: false, problem: 'short' });
    expect(validateReason('  abcde  ')).toEqual({ ok: true, value: 'abcde' });
    expect(validateReason('a'.repeat(1000)).ok).toBe(true);
    expect(validateReason('a'.repeat(1001))).toEqual({ ok: false, problem: 'long' });
  });
});

describe('rejectionReason', () => {
  it('reads the reason the RPC appended to the notes', () => {
    expect(rejectionReason('\nRejection: Amount does not match')).toBe('Amount does not match');
    expect(rejectionReason('Paid late\nRejection: UTR not found')).toBe('UTR not found');
  });

  it('reads a reason that was stored alone (the claim had no notes)', () => {
    expect(rejectionReason('Amount does not match the statement')).toBe('Amount does not match the statement');
  });

  it('gives null when there is none', () => {
    expect(rejectionReason(null)).toBeNull();
    expect(rejectionReason('   ')).toBeNull();
    expect(rejectionReason('\nRejection:   ')).toBeNull();
  });
});

describe('shownRejectionReason', () => {
  it('reads the column first and the notes parser as the fallback', () => {
    expect(shownRejectionReason({ rejection_reason: 'From the column', claim_notes: 'old\nRejection: From notes' })).toBe('From the column');
    expect(shownRejectionReason({ rejection_reason: null, claim_notes: 'old\nRejection: From notes' })).toBe('From notes');
    expect(shownRejectionReason({ rejection_reason: '   ', claim_notes: 'Reason alone' })).toBe('Reason alone');
    expect(shownRejectionReason({ rejection_reason: null, claim_notes: null })).toBeNull();
  });

  it('parses the new column from the RPC row', () => {
    expect(row({ rejection_reason: 'Amount does not match' }).rejection_reason).toBe('Amount does not match');
    expect(row().rejection_reason).toBeNull();
    expect(() => parseQueue([raw({ rejection_reason: 7 })])).toThrow();
  });
});

describe('normalizeSearch', () => {
  it('removes spaces and dashes from a phone-looking search, nothing else', () => {
    expect(normalizeSearch('+91 98765 00012')).toBe('+919876500012');
    expect(normalizeSearch(' 98765-00012 ')).toBe('9876500012');
    expect(normalizeSearch('500000000004')).toBe('500000000004');
  });

  it('leaves names and mixed text alone (only trimmed)', () => {
    expect(normalizeSearch('  Seed Donor 12 ')).toBe('Seed Donor 12');
    expect(normalizeSearch('ab 12')).toBe('ab 12');
    expect(normalizeSearch('   ')).toBe('');
  });
});
