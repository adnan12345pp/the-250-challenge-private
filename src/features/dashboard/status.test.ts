import { describe, expect, it } from 'vitest';
import {
  describeState,
  earlierPendingNotice,
  formatCycleLabel,
  parseEarlierPendingCycle,
  parseMyStatus,
  parseProfiles,
  pickProfile,
  type MyStatus,
} from './status';

const payload = {
  profile_id: '11111111-1111-4111-8111-111111111111',
  full_name: 'Amina Khan',
  care_of: 'Mr Hameed',
  is_active: true,
  deactivated_from_cycle: null,
  cycle_id: '2026-11',
  shares: 2,
  next_shares: null,
  expected_amount: 500,
  payment_status: 'NOT_PAID',
  can_pay: true,
  payment_ref: 'K7M4XQ',
  status_reason: null,
  status_reason_kind: null,
  earlier_pending_cycle: null,
};

function status(overrides: Partial<MyStatus> = {}): MyStatus {
  return { ...parseMyStatus(payload), ...overrides };
}

describe('parseMyStatus', () => {
  it('accepts a valid payload', () => {
    expect(parseMyStatus(payload)).toEqual(payload);
  });

  it('accepts a queued next_shares and a missing next_shares key', () => {
    expect(parseMyStatus({ ...payload, next_shares: 3 }).next_shares).toBe(3);
    const { next_shares: _omitted, ...withoutKey } = payload;
    expect(parseMyStatus(withoutKey).next_shares).toBeNull();
  });

  it('accepts a missing or null payment_ref and rejects a wrong type', () => {
    expect(parseMyStatus(payload).payment_ref).toBe('K7M4XQ');
    expect(parseMyStatus({ ...payload, payment_ref: null }).payment_ref).toBeNull();
    const { payment_ref: _omitted, ...withoutKey } = payload;
    expect(parseMyStatus(withoutKey).payment_ref).toBeNull();
    expect(() => parseMyStatus({ ...payload, payment_ref: 123 })).toThrow();
  });

  it('reads the rejection or reversal reason, and tolerates payloads without the keys', () => {
    const rejected = parseMyStatus({ ...payload, payment_status: 'REJECTED', status_reason: 'Amount does not match', status_reason_kind: 'REJECTED' });
    expect(rejected.status_reason).toBe('Amount does not match');
    expect(rejected.status_reason_kind).toBe('REJECTED');
    const reversed = parseMyStatus({ ...payload, status_reason: 'Not found in the statement', status_reason_kind: 'REVERSED' });
    expect(reversed.status_reason_kind).toBe('REVERSED');
    const { status_reason: _a, status_reason_kind: _b, ...older } = payload;
    expect(parseMyStatus(older).status_reason).toBeNull();
    expect(parseMyStatus(older).status_reason_kind).toBeNull();
  });

  it('treats a reason without a kind, a kind without a reason, or a blank reason as no reason', () => {
    expect(parseMyStatus({ ...payload, status_reason: 'x', status_reason_kind: null }).status_reason).toBeNull();
    expect(parseMyStatus({ ...payload, status_reason: null, status_reason_kind: 'REJECTED' }).status_reason_kind).toBeNull();
    expect(parseMyStatus({ ...payload, status_reason: '   ', status_reason_kind: 'REJECTED' }).status_reason).toBeNull();
  });

  it('rejects a wrong type or an unknown kind for the reason', () => {
    expect(() => parseMyStatus({ ...payload, status_reason: 5 })).toThrow();
    expect(() => parseMyStatus({ ...payload, status_reason: 'x', status_reason_kind: 'OTHER' })).toThrow();
  });

  it('accepts null shares and amount (no commitment found)', () => {
    const parsed = parseMyStatus({ ...payload, shares: null, expected_amount: null });
    expect(parsed.shares).toBeNull();
    expect(parsed.expected_amount).toBeNull();
  });

  it.each([
    ['not an object', 'text'],
    ['null', null],
    ['an array', []],
    ['missing profile_id', { ...payload, profile_id: undefined }],
    ['wrong is_active type', { ...payload, is_active: 'yes' }],
    ['wrong shares type', { ...payload, shares: '2' }],
    ['unknown status', { ...payload, payment_status: 'PAID' }],
    ['missing can_pay', { ...payload, can_pay: undefined }],
    ['empty cycle', { ...payload, cycle_id: '' }],
  ])('rejects %s', (_label, value) => {
    expect(() => parseMyStatus(value)).toThrow();
  });
});

describe('parseProfiles', () => {
  const row = {
    id: 'a',
    full_name: 'Amina Khan',
    care_of: null,
    is_active: true,
    deactivated_from_cycle: null,
  };

  it('accepts a list, including an empty one', () => {
    expect(parseProfiles([row])).toEqual([row]);
    expect(parseProfiles([])).toEqual([]);
  });

  it('rejects bad rows and non-lists', () => {
    expect(() => parseProfiles([{ ...row, is_active: 'x' }])).toThrow();
    expect(() => parseProfiles({})).toThrow();
    expect(() => parseProfiles(null)).toThrow();
  });
});

describe('describeState', () => {
  it('shows a deactivated profile without any pay panel', () => {
    expect(describeState(status({ is_active: false }))).toEqual({ kind: 'deactivated', scheduledFrom: null, showPay: false });
    expect(describeState(status({ is_active: false, payment_status: 'NOT_PAID' })).showPay).toBe(false);
  });

  it('shows the pay panel for NOT_PAID when payment is possible', () => {
    expect(describeState(status())).toEqual({ kind: 'pay', scheduledFrom: null, showPay: true });
  });

  it('reports payments as not open when there is nothing to pay against yet', () => {
    expect(describeState(status({ can_pay: false })).kind).toBe('notOpen');
    expect(describeState(status({ can_pay: false })).showPay).toBe(false);
  });

  it('shows PENDING and VERIFIED without a pay panel', () => {
    expect(describeState(status({ payment_status: 'PENDING', can_pay: false }))).toEqual({ kind: 'pending', scheduledFrom: null, showPay: false });
    expect(describeState(status({ payment_status: 'VERIFIED', can_pay: false }))).toEqual({ kind: 'verified', scheduledFrom: null, showPay: false });
  });

  it('lets a REJECTED claim be paid and submitted again', () => {
    expect(describeState(status({ payment_status: 'REJECTED', can_pay: true }))).toEqual({ kind: 'rejected', scheduledFrom: null, showPay: true });
    expect(describeState(status({ payment_status: 'REJECTED', can_pay: false })).kind).toBe('notOpen');
  });

  it('keeps the normal state and adds the month when a deactivation is scheduled', () => {
    expect(describeState(status({ deactivated_from_cycle: '2026-12' }))).toEqual({ kind: 'pay', scheduledFrom: '2026-12', showPay: true });
    expect(describeState(status({ deactivated_from_cycle: '2026-12', payment_status: 'VERIFIED', can_pay: false })).scheduledFrom).toBe('2026-12');
  });
});

describe('formatCycleLabel', () => {
  it('formats YYYY-MM as a month name and year', () => {
    expect(formatCycleLabel('2026-11')).toBe('November 2026');
    expect(formatCycleLabel('2027-01')).toBe('January 2027');
  });

  it('returns other text unchanged', () => {
    expect(formatCycleLabel('2026-13')).toBe('2026-13');
    expect(formatCycleLabel('soon')).toBe('soon');
  });
});

describe('pickProfile', () => {
  const list = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];

  it('returns the requested profile when it exists', () => {
    expect(pickProfile(list, 'b')).toBe('b');
  });

  it('falls back to the first profile', () => {
    expect(pickProfile(list, 'zzz')).toBe('a');
    expect(pickProfile(list, null)).toBe('a');
  });

  it('returns null for an empty list', () => {
    expect(pickProfile([], 'a')).toBeNull();
    expect(pickProfile([], null)).toBeNull();
  });
});

describe('earlier_pending_cycle (a claim of an earlier month still being checked)', () => {
  it('is read as a month, and missing, null or malformed means nothing earlier (never throws)', () => {
    expect(parseMyStatus({ ...payload, earlier_pending_cycle: '2026-11' }).earlier_pending_cycle).toBe('2026-11');
    const { earlier_pending_cycle: _omitted, ...older } = payload;
    expect(parseMyStatus(older).earlier_pending_cycle).toBeNull(); // frontend deployed before the migration
    expect(parseMyStatus({ ...payload, earlier_pending_cycle: null }).earlier_pending_cycle).toBeNull();
    for (const bad of ['', 'November', '2026-13', '2026-00', '2026-1', '2026-11-01', ' 2026-11', 5, {}, [], true]) {
      expect(parseMyStatus({ ...payload, earlier_pending_cycle: bad }).earlier_pending_cycle).toBeNull();
      expect(parseEarlierPendingCycle(bad)).toBeNull();
    }
  });

  it('shows nothing without an earlier pending month', () => {
    expect(earlierPendingNotice(status())).toBeNull();
  });

  it('names the earlier month and says December (this month) still has to be paid, while the pay card is shown', () => {
    const text = earlierPendingNotice(status({ cycle_id: '2026-12', earlier_pending_cycle: '2026-11' }));
    expect(text).toBe('Your payment for November 2026 is still being checked by the Trust office. You still need to pay for December 2026.');
    // a rejected claim of this month can pay again: the pay card is shown, so the sentence is too
    expect(earlierPendingNotice(status({ cycle_id: '2026-12', earlier_pending_cycle: '2026-10', payment_status: 'REJECTED' }))).toContain('You still need to pay for December 2026.');
  });

  it('drops the "still need to pay" sentence when nothing can be paid now, and never says this month is paid', () => {
    const base = { cycle_id: '2026-12', earlier_pending_cycle: '2026-11' } as const;
    const only = 'Your payment for November 2026 is still being checked by the Trust office.';
    expect(earlierPendingNotice(status({ ...base, payment_status: 'VERIFIED', can_pay: false }))).toBe(only);
    expect(earlierPendingNotice(status({ ...base, payment_status: 'PENDING', can_pay: false }))).toBe(only);
    expect(earlierPendingNotice(status({ ...base, can_pay: false }))).toBe(only); // month not open yet
    expect(earlierPendingNotice(status({ ...base, is_active: false, can_pay: false }))).toBe(only); // deactivated
    for (const s of [status(base), status({ ...base, payment_status: 'VERIFIED' }), status({ ...base, can_pay: false })]) {
      expect(earlierPendingNotice(s)).not.toMatch(/\bpaid\b.*(December|this month)|is paid|verified/i);
    }
  });

  it('does not change what the pay card does: showPay depends on the current month only', () => {
    expect(describeState(status({ earlier_pending_cycle: '2026-11' })).showPay).toBe(true);
    expect(describeState(status({ earlier_pending_cycle: '2026-11' }))).toEqual(describeState(status()));
  });
});
