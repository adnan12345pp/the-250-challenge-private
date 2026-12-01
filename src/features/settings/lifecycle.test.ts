import { describe, expect, it } from 'vitest';
import { parseMyStatus, type MyStatus } from '../dashboard/status';
import {
  confirmText,
  describeLifecycle,
  lifecycleErrorText,
  lifecycleResultMessage,
  mapLifecycleError,
  parseLifecycleResult,
} from './lifecycle';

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

describe('describeLifecycle (the rules of deactivate / reactivate)', () => {
  it('unpaid or rejected: stops now', () => {
    expect(describeLifecycle(status())).toBe('deactivateNow');
    expect(describeLifecycle(status({ payment_status: 'REJECTED' }))).toBe('deactivateNow');
  });

  it('verified this month: stops next month', () => {
    expect(describeLifecycle(status({ payment_status: 'VERIFIED' }))).toBe('deactivateNext');
  });

  it('a pending claim blocks deactivation', () => {
    expect(describeLifecycle(status({ payment_status: 'PENDING' }))).toBe('blockedPending');
  });

  it('a scheduled deactivation can be cancelled, whatever the claim status', () => {
    expect(describeLifecycle(status({ deactivated_from_cycle: '2026-12', payment_status: 'VERIFIED' }))).toBe('scheduled');
    expect(describeLifecycle(status({ deactivated_from_cycle: '2026-12', payment_status: 'PENDING' }))).toBe('scheduled');
  });

  it('a deactivated profile is reactivated', () => {
    expect(describeLifecycle(status({ is_active: false, deactivated_from_cycle: '2026-11' }))).toBe('inactive');
  });
});

describe('confirmText', () => {
  it('says when it stops, what happens to the shares, and that a verified month needs nothing more', () => {
    expect(confirmText(status(), 'deactivateNow')).toMatch(/stops now/);
    expect(confirmText(status(), 'deactivateNow')).toContain('2 shares');
    expect(confirmText(status({ shares: 1 }), 'deactivateNow')).toContain('(1 share) go back');
    const next = confirmText(status({ payment_status: 'VERIFIED' }), 'deactivateNext');
    expect(next).toContain('November 2026');
    expect(next).toContain('December 2026');
    expect(next).toMatch(/Nothing more to pay/);
  });

  it('rolls the next month over the year end', () => {
    expect(confirmText(status({ cycle_id: '2026-12', payment_status: 'VERIFIED' }), 'deactivateNext')).toContain('January 2027');
  });

  it('reactivation text shows the amount that is due again', () => {
    const text = confirmText(status({ is_active: false, shares: 3 }), 'inactive');
    expect(text).toContain('₹750');
    expect(text).toContain('3 shares');
    expect(text).toContain('November 2026');
  });
});

describe('mapLifecycleError (RPC messages)', () => {
  it('maps deactivate errors', () => {
    expect(mapLifecycleError({ message: 'Deactivation blocked: a payment claim is awaiting admin verification.' })).toEqual({ key: 'pendingClaim' });
    expect(mapLifecycleError({ message: 'This profile is already deactivated.' })).toEqual({ key: 'alreadyInactive' });
    expect(mapLifecycleError({ message: 'Deactivation is already scheduled from 2026-12.' })).toEqual({ key: 'alreadyScheduled' });
  });

  it('maps reactivate errors with the numbers, next-month variant first', () => {
    expect(mapLifecycleError({ message: 'This profile is already active.' })).toEqual({ key: 'alreadyActive' });
    expect(mapLifecycleError({ message: 'No commitment found for this profile.' })).toEqual({ key: 'noCommitment' });
    expect(mapLifecycleError({ message: 'Not enough shares available to reactivate. Needed: 5, remaining: 2.' })).toEqual({
      key: 'notEnough',
      needed: 5,
      remaining: 2,
    });
    expect(mapLifecycleError({ message: 'Not enough shares available for next month. Remaining: 1.' })).toEqual({
      key: 'notEnoughNext',
      remaining: 1,
    });
  });

  it('falls back to network and generic', () => {
    expect(mapLifecycleError({ message: 'Failed to fetch' })).toEqual({ key: 'network' });
    expect(mapLifecycleError({ message: 'something else' })).toEqual({ key: 'generic' });
    expect(mapLifecycleError(undefined)).toEqual({ key: 'generic' });
  });

  it('fills the numbers into the text and keeps banned wording out', () => {
    expect(lifecycleErrorText({ key: 'notEnough', needed: 1234, remaining: 2 })).toBe(
      'Not enough shares are available to reactivate. Needed: 1,234, remaining: 2.',
    );
    for (const key of ['pendingClaim', 'alreadyInactive', 'alreadyScheduled', 'alreadyActive', 'noCommitment', 'network', 'generic'] as const) {
      expect(lifecycleErrorText({ key })).not.toMatch(new RegExp('ban' + 'k', 'i'));
      expect(lifecycleErrorText({ key })).not.toMatch(/\{/);
    }
  });
});

describe('parseLifecycleResult and lifecycleResultMessage', () => {
  it('parses the four RPC results', () => {
    expect(parseLifecycleResult({ success: true, status: 'DEACTIVATED', effective_cycle: '2026-11' }).status).toBe('DEACTIVATED');
    expect(parseLifecycleResult({ success: true, status: 'SCHEDULED', effective_cycle: '2026-12' }).effective_cycle).toBe('2026-12');
    expect(parseLifecycleResult({ success: true, status: 'REACTIVATED', effective_cycle: '2026-11' }).status).toBe('REACTIVATED');
    expect(parseLifecycleResult({ success: true, status: 'SCHEDULED_DEACTIVATION_CANCELLED' }).effective_cycle).toBeNull();
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseLifecycleResult(null)).toThrow();
    expect(() => parseLifecycleResult({ status: 'WHAT' })).toThrow();
  });

  it('writes a notice for each result', () => {
    expect(lifecycleResultMessage({ status: 'DEACTIVATED', effective_cycle: '2026-11' })).toMatch(/deactivated/);
    expect(lifecycleResultMessage({ status: 'SCHEDULED', effective_cycle: '2026-12' })).toContain('December 2026');
    expect(lifecycleResultMessage({ status: 'REACTIVATED', effective_cycle: '2026-11' })).toContain('November 2026');
    expect(lifecycleResultMessage({ status: 'SCHEDULED_DEACTIVATION_CANCELLED', effective_cycle: null })).toMatch(/cancelled/);
  });
});
