import { describe, expect, it } from 'vitest';
import { parseMyStatus, type MyStatus } from '../dashboard/status';
import {
  effectiveText,
  mapShareError,
  nextCycleOf,
  parseShareChangeResult,
  planShareChange,
  shareBaseline,
  shareBounds,
  shareChangeAllowed,
  shareErrorText,
  shareResultMessage,
} from './shares';

const payload = {
  profile_id: '11111111-1111-4111-8111-111111111111',
  full_name: 'Amina Khan',
  care_of: null,
  is_active: true,
  deactivated_from_cycle: null,
  cycle_id: '2026-11',
  shares: 2,
  next_shares: null,
  expected_amount: 500,
  payment_status: 'NOT_PAID',
  can_pay: true,
  payment_ref: 'K7M4XQ',
};

function status(overrides: Partial<MyStatus> = {}): MyStatus {
  return { ...parseMyStatus(payload), ...overrides };
}

describe('nextCycleOf', () => {
  it('moves to the next month and across the year end', () => {
    expect(nextCycleOf('2026-11')).toBe('2026-12');
    expect(nextCycleOf('2026-12')).toBe('2027-01');
    expect(nextCycleOf('2026-01')).toBe('2026-02');
    expect(nextCycleOf('2026-09')).toBe('2026-10');
  });

  it('returns anything that is not YYYY-MM unchanged', () => {
    expect(nextCycleOf('nope')).toBe('nope');
    expect(nextCycleOf('2026-13')).toBe('2026-13');
  });
});

describe('planShareChange (mirrors request_share_change)', () => {
  it('applies now when there is no PENDING or VERIFIED claim', () => {
    for (const payment_status of ['NOT_PAID', 'REJECTED'] as const) {
      const plan = planShareChange(status({ payment_status }), 3);
      expect(plan.mode).toBe('now');
      expect(plan.effectiveCycle).toBe('2026-11');
      expect(plan.targetAmount).toBe(750);
      expect(plan.currentAmount).toBe(500);
      expect(plan.blocked).toBe(false);
    }
  });

  it('goes to next month when a claim is PENDING or VERIFIED, for increases and decreases', () => {
    for (const payment_status of ['PENDING', 'VERIFIED'] as const) {
      expect(planShareChange(status({ payment_status }), 5)).toMatchObject({ mode: 'next', effectiveCycle: '2026-12' });
      expect(planShareChange(status({ payment_status }), 1)).toMatchObject({ mode: 'next', effectiveCycle: '2026-12' });
    }
  });

  it('rolls the next-month cycle over the year end', () => {
    expect(planShareChange(status({ cycle_id: '2026-12', payment_status: 'VERIFIED' }), 3).effectiveCycle).toBe('2027-01');
  });

  it('reports no change for the current value without a queued change', () => {
    expect(planShareChange(status(), 2)).toMatchObject({ mode: 'unchanged', effectiveCycle: null });
  });

  it('clears the queue when the current value is chosen while a change is queued', () => {
    const plan = planShareChange(status({ next_shares: 4, payment_status: 'VERIFIED' }), 2);
    expect(plan).toMatchObject({ mode: 'cancelQueue', effectiveCycle: '2026-12' });
  });

  it('cannot apply now while this month has no cycle yet (can_pay false, not paid)', () => {
    const plan = planShareChange(status({ can_pay: false }), 3);
    expect(plan.mode).toBe('now');
    expect(plan.blocked).toBe(true);
    // a next-month change does not depend on the cycle being open
    expect(planShareChange(status({ can_pay: false, payment_status: 'VERIFIED' }), 3).blocked).toBe(false);
  });
});

describe('shareBaseline and shareBounds', () => {
  it('starts on the queued value, else the current shares', () => {
    expect(shareBaseline(status())).toBe(2);
    expect(shareBaseline(status({ next_shares: 5 }))).toBe(5);
  });

  it('allows 1 up to current shares plus the remaining shares', () => {
    expect(shareBounds(status(), 10)).toEqual({ min: 1, max: 12 });
    expect(shareBounds(status(), 0)).toEqual({ min: 1, max: 2 });
  });

  it('never goes above 4,000 and never below the queued value', () => {
    expect(shareBounds(status({ shares: 3990 }), 500).max).toBe(4000);
    expect(shareBounds(status({ next_shares: 9 }), 0).max).toBe(9);
  });

  it('only goes down when the remaining shares are unknown', () => {
    expect(shareBounds(status(), null)).toEqual({ min: 1, max: 2 });
  });
});

describe('shareChangeAllowed', () => {
  it('needs an active profile with a commitment', () => {
    expect(shareChangeAllowed(status())).toBe(true);
    expect(shareChangeAllowed(status({ is_active: false }))).toBe(false);
    expect(shareChangeAllowed(status({ shares: null }))).toBe(false);
  });

  it('stays allowed while a deactivation is only scheduled', () => {
    expect(shareChangeAllowed(status({ deactivated_from_cycle: '2026-12' }))).toBe(true);
  });
});

describe('mapShareError (request_share_change messages)', () => {
  it('maps the capacity messages, next-month variants first', () => {
    expect(mapShareError({ message: 'All 4,000 shares are already committed. Increase is not possible right now.' })).toEqual({ key: 'full' });
    expect(mapShareError({ message: 'All 4,000 shares are already committed for next month. Increase is not possible right now.' })).toEqual({ key: 'fullNext' });
    expect(mapShareError({ message: 'Not enough shares available. Remaining: 7.' })).toEqual({ key: 'notEnough', remaining: 7 });
    expect(mapShareError({ message: 'Not enough shares available for next month. Remaining: 3.' })).toEqual({ key: 'notEnoughNext', remaining: 3 });
  });

  it('maps the other known messages', () => {
    expect(mapShareError({ message: 'Cycle 2026-11 is not initialized yet. Share changes are not possible until it is.' })).toEqual({ key: 'notOpen' });
    expect(mapShareError({ message: 'This profile is not active.' })).toEqual({ key: 'inactive' });
    expect(mapShareError({ message: 'Failed to fetch' })).toEqual({ key: 'network' });
    expect(mapShareError({ message: 'something else' })).toEqual({ key: 'generic' });
    expect(mapShareError(null)).toEqual({ key: 'generic' });
  });

  it('fills the remaining number into the text and keeps banned wording out', () => {
    expect(shareErrorText({ key: 'notEnough', remaining: 1234 })).toContain('1,234');
    for (const key of ['full', 'fullNext', 'notOpen', 'inactive', 'network', 'generic'] as const) {
      expect(shareErrorText({ key })).not.toMatch(new RegExp('ban' + 'k', 'i'));
    }
  });
});

describe('parseShareChangeResult and shareResultMessage', () => {
  it('parses the RPC results', () => {
    expect(parseShareChangeResult({ success: true, status: 'APPLIED', effective_cycle: '2026-11', shares_now: 3, shares_next: null })).toEqual({
      status: 'APPLIED',
      effective_cycle: '2026-11',
      shares_now: 3,
      shares_next: null,
    });
    expect(parseShareChangeResult({ status: 'NO_CHANGE', effective_cycle: null, shares_now: 2, shares_next: null }).status).toBe('NO_CHANGE');
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseShareChangeResult(null)).toThrow();
    expect(() => parseShareChangeResult({ status: 'WHAT', shares_now: 1 })).toThrow();
    expect(() => parseShareChangeResult({ status: 'APPLIED', shares_now: 'x' })).toThrow();
  });

  it('says "1 share", never "1 shares"', () => {
    expect(shareResultMessage({ status: 'SCHEDULED', effective_cycle: '2026-12', shares_now: 3, shares_next: 1 })).toContain('(1 share)');
    expect(shareResultMessage({ status: 'APPLIED', effective_cycle: '2026-11', shares_now: 1, shares_next: null })).toContain('(1 share)');
    expect(shareResultMessage({ status: 'APPLIED', effective_cycle: '2026-11', shares_now: 2, shares_next: null })).toContain('(2 shares)');
  });

  it('writes a notice for applied, scheduled and cleared changes', () => {
    expect(shareResultMessage({ status: 'APPLIED', effective_cycle: '2026-11', shares_now: 3, shares_next: null })).toContain('₹750');
    const scheduled = shareResultMessage({ status: 'SCHEDULED', effective_cycle: '2026-12', shares_now: 2, shares_next: 5 });
    expect(scheduled).toContain('December 2026');
    expect(scheduled).toContain('₹1,250');
    expect(scheduled).toContain('₹500');
    expect(shareResultMessage({ status: 'SCHEDULED', effective_cycle: '2026-12', shares_now: 2, shares_next: null })).toMatch(/cancel/i);
    expect(shareResultMessage({ status: 'NO_CHANGE', effective_cycle: null, shares_now: 2, shares_next: null })).toMatch(/no change/i);
  });
});

describe('effectiveText', () => {
  it('names the month a change takes effect', () => {
    expect(effectiveText(planShareChange(status(), 3), status())).toContain('November 2026');
    const verified = status({ payment_status: 'VERIFIED' });
    const text = effectiveText(planShareChange(verified, 3), verified);
    expect(text).toContain('December 2026');
    expect(text).toContain('₹500');
  });

  it('explains a blocked change instead of promising it', () => {
    const closed = status({ can_pay: false });
    expect(effectiveText(planShareChange(closed, 3), closed)).toMatch(/payments have started/i);
  });
});
