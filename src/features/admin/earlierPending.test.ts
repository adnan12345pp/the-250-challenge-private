import { describe, expect, it } from 'vitest';
import {
  earlierPendingLink,
  earlierPendingMessage,
  NO_EARLIER_PENDING,
  readEarlierPending,
  summarizeEarlierPending,
  type EarlierPending,
} from './earlierPending';
import type { HistoryRow } from './history';

function row(cycle: string, status: HistoryRow['status'] = 'PENDING'): HistoryRow {
  return {
    claim_id: `c-${cycle}-${status}`,
    profile_id: 'p',
    full_name: 'Test Donor',
    care_of: null,
    phone_number: '+919876543210',
    payment_ref: 'ABCDEF',
    cycle_id: cycle,
    claimed_amount: 250,
    reference_no: null,
    status,
    claim_created_at: '2026-11-01T10:00:00+00:00',
    notes: null,
    rejection_reason: null,
    verified_payment_id: null,
    verified_at: null,
    reversal_reason: null,
  };
}

function summary(count: number, oldest: string, atLeast = false): EarlierPending {
  return { count, oldest, atLeast, months: [{ month: oldest, count }] };
}

describe('summarizeEarlierPending', () => {
  it('is empty when every pending claim is this month', () => {
    expect(summarizeEarlierPending([row('2026-12'), row('2026-12')], 2, '2026-12')).toEqual(NO_EARLIER_PENDING);
    expect(summarizeEarlierPending([], 0, '2026-12')).toEqual(NO_EARLIER_PENDING);
  });

  it('counts only earlier months, names the oldest and lists each month newest first', () => {
    const rows = [row('2026-12'), row('2026-11'), row('2026-10'), row('2026-11')];
    expect(summarizeEarlierPending(rows, 4, '2026-12')).toEqual({
      count: 3,
      oldest: '2026-10',
      atLeast: false,
      months: [
        { month: '2026-11', count: 2 },
        { month: '2026-10', count: 1 },
      ],
    });
  });

  it('crosses a year boundary correctly', () => {
    expect(summarizeEarlierPending([row('2026-12')], 1, '2027-01')).toEqual(summary(1, '2026-12'));
  });

  it('ignores claims that are not pending', () => {
    expect(summarizeEarlierPending([row('2026-11', 'VERIFIED'), row('2026-11', 'REJECTED')], 2, '2026-12').count).toBe(0);
  });

  it('marks the count as a lower bound when more exist than were returned', () => {
    expect(summarizeEarlierPending([row('2026-11')], 500, '2026-12')).toEqual(summary(1, '2026-11', true));
  });
});

describe('earlierPendingMessage', () => {
  it('says nothing when there is nothing', () => {
    expect(earlierPendingMessage(NO_EARLIER_PENDING)).toBeNull();
  });

  it('names the month and singular or plural', () => {
    expect(earlierPendingMessage(summary(1, '2026-11'))).toContain('1 payment from November 2026');
    const many = earlierPendingMessage(summary(3, '2026-10'));
    expect(many).toContain('3 payments');
    expect(many).toContain('October 2026');
  });

  it('says "at least" for a lower bound', () => {
    expect(earlierPendingMessage(summary(200, '2026-09', true))).toContain('At least 200');
  });

  it('says the month can be opened to verify or reject, and leaves no placeholder behind', () => {
    for (const s of [summary(1, '2026-11'), summary(4, '2026-11'), summary(4, '2026-11', true)]) {
      const message = earlierPendingMessage(s);
      expect(message).toMatch(/verify or reject/);
      expect(message).not.toMatch(/\{\w+\}/);
    }
  });
});

describe('readEarlierPending', () => {
  it('reads the RPC answer', () => {
    const data = [
      { ...row('2026-12'), total_count: 2 },
      { ...row('2026-11'), total_count: 2 },
    ];
    expect(readEarlierPending(data, '2026-12')).toEqual(summary(1, '2026-11'));
  });

  it('throws on a wrong shape', () => {
    expect(() => readEarlierPending({}, '2026-12')).toThrow();
  });
});

describe('earlierPendingLink', () => {
  it('opens the Payments queue of that month, where the claims can be verified or rejected', () => {
    expect(earlierPendingLink('2026-11')).toBe('/admin/payments?month=2026-11');
  });
});
