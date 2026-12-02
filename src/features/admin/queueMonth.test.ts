import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import api from './api.ts?raw';
import bulkBar from './BulkBar.tsx?raw';
import claimCard from './ClaimCard.tsx?raw';
import paymentCard from './PaymentCard.tsx?raw';
import paymentsPage from './PaymentsPage.tsx?raw';
import { monthOptions, parseQueueMonth } from './queueMonth';

describe('parseQueueMonth (?month= on /admin/payments)', () => {
  it('accepts an earlier month only; anything else is the current month', () => {
    expect(parseQueueMonth('2026-11', '2026-12')).toBe('2026-11');
    expect(parseQueueMonth('2026-12', '2027-01')).toBe('2026-12');
    for (const value of [null, '', 'all', 'garbage', '2026-13', '2026-12', '2027-01']) {
      expect(parseQueueMonth(value, '2026-12')).toBeNull();
    }
  });
});

describe('monthOptions (the Month selector)', () => {
  const earlier = {
    atLeast: false,
    months: [
      { month: '2026-11', count: 2 },
      { month: '2026-10', count: 1 },
    ],
  };

  it('lists the current month first, then every earlier month with claims waiting and how many', () => {
    expect(monthOptions('2026-12', earlier, null)).toEqual([
      { value: '', label: 'December 2026 (current)' },
      { value: '2026-11', label: 'November 2026 (2 waiting)' },
      { value: '2026-10', label: 'October 2026 (1 waiting)' },
    ]);
  });

  it('keeps the month being looked at when nothing of it is waiting any more', () => {
    expect(monthOptions('2026-12', { atLeast: false, months: [] }, '2026-11')).toEqual([
      { value: '', label: 'December 2026 (current)' },
      { value: '2026-11', label: 'November 2026' },
    ]);
  });

  it('says "+" when the counts are only a lower bound', () => {
    expect(monthOptions('2026-12', { ...earlier, atLeast: true }, null)[1].label).toBe('November 2026 (2+ waiting)');
  });

  it('has only the current month when nothing earlier is waiting', () => {
    expect(monthOptions('2026-12', { atLeast: false, months: [] }, null)).toHaveLength(1);
  });
});

// No DOM test setup in this project: the wiring is guarded by reading the source.
describe('acting on an earlier month: what the screen says and sends', () => {
  it('says which month is shown and that changes count for it only', () => {
    expect(copy.admin.payments.month.viewing).toBe('You are looking at {month}. Changes here count for {name} only.');
    expect(paymentsPage).toContain('copy.admin.payments.month.viewing');
  });

  it('warns that the month is closed before a rejection or a reversal, single and bulk', () => {
    const earlierCopy = copy.admin.payments.earlier;
    for (const text of [earlierCopy.reject, earlierCopy.reverse, earlierCopy.bulkReject]) {
      expect(text).toContain('{month} is closed');
      expect(text).toContain('cannot pay for {month} in the app');
    }
    expect(paymentCard).toContain('payment.earlier.reject, { month: earlierMonth }');
    expect(paymentCard).toContain('payment.earlier.reverse, { month: earlierMonth }');
    expect(paymentCard).toContain('payment.earlier.verify, { month: earlierMonth }');
    expect(bulkBar).toContain('copy.admin.payments.earlier.bulkReject');
    expect(bulkBar).toContain('copy.admin.payments.earlier.bulkVerify');
    expect(claimCard).toContain('payments.earlier.reverse, { month }');
  });

  it('never says the donor can report a new payment for a closed month', () => {
    const earlierCopy = copy.admin.payments.earlier;
    for (const text of [earlierCopy.reverseBody, earlierCopy.reversed]) expect(text).not.toMatch(/report a new payment/i);
    expect(paymentCard).toContain('earlierMonth === null ? payment.reverseBody : payment.earlier.reverseBody');
    expect(claimCard).toContain('older ? payments.earlier.reverseBody : payments.reverseBody');
    expect(claimCard).toContain('older ? fill(payments.earlier.reversed, { month }) : payments.notices.reversed');
  });

  it('sends the month to the database only for an earlier month', () => {
    expect(api).toContain('...(params.month === null ? {} : { p_cycle_id: params.month })');
    expect(api).toContain('month === null ? {} : { p_cycle_id: month }');
  });

  it('never shows rows of one month under another, and drops open panels on a month change', () => {
    expect(paymentsPage).toContain('queue.data.month === month ? queue.data : null');
    expect(paymentsPage).toContain("key={`${month ?? 'current'}-${row.profile_id}-${row.claim_id ?? ''}`}");
    expect(paymentsPage).toContain("key={month ?? 'current'}");
  });

  it('points the duplicate-UTR link at History, which searches every month', () => {
    expect(paymentCard).toContain('/admin/history?month=all&q=${encodeURIComponent(row.reference_no)}');
    expect(copy.admin.payments.findDuplicate).toBe('Find them in History');
  });
});
