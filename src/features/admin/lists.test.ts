import { describe, expect, it } from 'vitest';
import {
  currentCycleIST,
  historyReason,
  historyRpcStatus,
  isPreviousMonth,
  parseHistory,
  parseHistoryFilter,
  parseMonthParam,
  resolveMonth,
  parseProfileParam,
  type HistoryRow,
} from './history';
import { directoryRpcStatus, parseDirectory, parseDirectoryFilter, sharesLogin } from './profiles';
import { mapResetFailure, parseResetResult, readErrorCode } from './resetAnswers';

function dir(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    profile_id: '11111111-1111-4111-8111-111111111111',
    full_name: 'Amina Khan',
    care_of: 'Mr Hameed',
    phone_number: '+919876540001',
    payment_ref: 'K7M4XQ',
    shares: 2,
    next_shares: null,
    status: 'ACTIVE',
    joined_at: '2026-11-01T10:00:00+00:00',
    has_login: true,
    login_profile_count: 2,
    total_count: 7,
    ...overrides,
  };
}

function hist(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    claim_id: 'c0000000-0000-4000-8000-000000000001',
    profile_id: '11111111-1111-4111-8111-111111111111',
    full_name: 'Amina Khan',
    care_of: null,
    phone_number: '+919876540001',
    payment_ref: 'K7M4XQ',
    cycle_id: '2026-11',
    claimed_amount: '500.00',
    reference_no: '111111111111',
    status: 'VERIFIED',
    claim_created_at: '2026-11-21T10:10:00+00:00',
    notes: null,
    rejection_reason: null,
    verified_payment_id: 'vp-1',
    verified_at: '2026-11-21T11:00:00+00:00',
    reversal_reason: null,
    total_count: 4,
    ...overrides,
  };
}

describe('parseDirectory', () => {
  it('parses rows and the total', () => {
    const page = parseDirectory([dir(), dir({ profile_id: 'p2', total_count: 7 })]);
    expect(page.rows).toHaveLength(2);
    expect(page.total).toBe(7);
    expect(page.rows[0].login_profile_count).toBe(2);
  });

  it('accepts a profile without a login or a commitment, and an empty page', () => {
    const row = parseDirectory([dir({ has_login: false, login_profile_count: 0, shares: null, phone_number: null })]).rows[0];
    expect(row.has_login).toBe(false);
    expect(row.shares).toBeNull();
    expect(parseDirectory([])).toEqual({ rows: [], total: 0 });
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseDirectory(null)).toThrow();
    expect(() => parseDirectory([null])).toThrow();
    expect(() => parseDirectory([dir({ status: 'PAUSED' })])).toThrow();
    expect(() => parseDirectory([dir({ has_login: 'yes' })])).toThrow();
    expect(() => parseDirectory([dir({ phone_number: 5 })])).toThrow();
  });

  it('says when a login has other profiles', () => {
    expect(sharesLogin(parseDirectory([dir()]).rows[0])).toBe(true);
    expect(sharesLogin(parseDirectory([dir({ login_profile_count: 1 })]).rows[0])).toBe(false);
    expect(sharesLogin(parseDirectory([dir({ has_login: false, login_profile_count: 0 })]).rows[0])).toBe(false);
  });

  it('reads the status filter from the URL', () => {
    expect(parseDirectoryFilter(null)).toBe('ALL');
    expect(parseDirectoryFilter('nonsense')).toBe('ALL');
    expect(parseDirectoryFilter('DEACTIVATED')).toBe('DEACTIVATED');
    expect(directoryRpcStatus('ALL')).toBeNull();
    expect(directoryRpcStatus('ACTIVE')).toBe('ACTIVE');
  });
});

describe('parseHistory', () => {
  it('parses rows, numeric strings and the total', () => {
    const page = parseHistory([hist()]);
    expect(page.rows[0].claimed_amount).toBe(500);
    expect(page.total).toBe(4);
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseHistory({})).toThrow();
    expect(() => parseHistory([hist({ status: 'NOT_PAID' })])).toThrow();
    expect(() => parseHistory([hist({ claimed_amount: 'x' })])).toThrow();
    expect(() => parseHistory([hist({ reversal_reason: 3 })])).toThrow();
  });

  it('reads filters, month and profile parameters safely', () => {
    expect(parseHistoryFilter(null)).toBe('ALL');
    expect(parseHistoryFilter('REVERSED')).toBe('REVERSED');
    expect(parseHistoryFilter('NOT_PAID')).toBe('ALL');
    expect(historyRpcStatus('ALL')).toBeNull();
    expect(parseMonthParam('2026-11')).toBe('2026-11');
    expect(parseMonthParam('2026-13')).toBeNull();
    expect(parseMonthParam('')).toBeNull();
    expect(parseMonthParam(null)).toBeNull();
    expect(parseProfileParam('11111111-1111-4111-8111-111111111111')).toBe('11111111-1111-4111-8111-111111111111');
    expect(parseProfileParam('not-a-uuid')).toBeNull();
    expect(parseProfileParam(null)).toBeNull();
  });
});

describe('cycles and reasons', () => {
  it('finds the month on the Asia/Kolkata clock', () => {
    expect(currentCycleIST(new Date('2026-11-21T10:00:00Z'))).toBe('2026-11');
    // 18:45 UTC on 30 Nov is already 1 Dec in India
    expect(currentCycleIST(new Date('2026-11-30T18:45:00Z'))).toBe('2026-12');
    expect(currentCycleIST(new Date('2026-11-30T18:15:00Z'))).toBe('2026-11');
    expect(currentCycleIST(new Date('2026-12-31T19:00:00Z'))).toBe('2027-01');
  });

  it('warns only for an earlier month', () => {
    expect(isPreviousMonth('2026-10', '2026-11')).toBe(true);
    expect(isPreviousMonth('2025-12', '2026-01')).toBe(true);
    expect(isPreviousMonth('2026-11', '2026-11')).toBe(false);
  });

  it('shows the rejection reason (column first) or the reversal reason, nothing else', () => {
    const rejected = parseHistory([hist({ status: 'REJECTED', verified_payment_id: null, rejection_reason: 'Amount does not match' })]).rows[0];
    expect(historyReason(rejected)).toBe('Amount does not match');
    const oldRejected = parseHistory([hist({ status: 'REJECTED', verified_payment_id: null, notes: 'x\nRejection: UTR not found' })]).rows[0];
    expect(historyReason(oldRejected)).toBe('UTR not found');
    const reversed: HistoryRow = parseHistory([hist({ status: 'REVERSED', verified_payment_id: null, reversal_reason: ' Not in statement ' })]).rows[0];
    expect(historyReason(reversed)).toBe('Not in statement');
    expect(historyReason(parseHistory([hist()]).rows[0])).toBeNull();
  });
});

describe('reset password answers', () => {
  it('maps each Edge Function status', () => {
    expect(mapResetFailure(401, 'invalid_token')).toBe('signedOut');
    expect(mapResetFailure(403, 'not_admin')).toBe('notAdmin');
    expect(mapResetFailure(404, 'profile_not_found')).toBe('notFound');
    expect(mapResetFailure(409, 'profile_has_no_login')).toBe('noLogin');
    expect(mapResetFailure(500, 'reset_failed')).toBe('server');
    expect(mapResetFailure(502, null)).toBe('server');
    expect(mapResetFailure(400, 'invalid_profile_id')).toBe('generic');
    expect(mapResetFailure(405, 'method_not_allowed')).toBe('generic');
  });

  it('a call that never got an answer is a network problem', () => {
    expect(mapResetFailure(null, null)).toBe('network');
  });

  it('reads the temporary password only from a complete 200 answer', () => {
    expect(parseResetResult({ ok: true, temporary_password: 'Abcd2345wxyz', audit_logged: true })).toBe('Abcd2345wxyz');
    expect(() => parseResetResult(null)).toThrow();
    expect(() => parseResetResult({ ok: false })).toThrow();
    expect(() => parseResetResult({ ok: true })).toThrow();
    expect(() => parseResetResult({ ok: true, temporary_password: 'short' })).toThrow();
  });

  it('never puts the password into an error message', () => {
    try {
      parseResetResult({ ok: true, temporary_password: 123 });
    } catch (error) {
      expect(String(error)).not.toMatch(/123/);
    }
  });

  it('reads the error code of a failed answer', () => {
    expect(readErrorCode({ error: 'not_admin' })).toBe('not_admin');
    expect(readErrorCode({})).toBeNull();
    expect(readErrorCode(null)).toBeNull();
    expect(readErrorCode({ error: 5 })).toBeNull();
  });
});

describe('resolveMonth (History month default)', () => {
  it('defaults to the current month, "all" means every month, a valid month wins', () => {
    expect(resolveMonth(null, '2026-12', null)).toBe('2026-12');
    expect(resolveMonth('', '2026-12', null)).toBe('2026-12');
    expect(resolveMonth('garbage', '2026-12', null)).toBe('2026-12');
    expect(resolveMonth('all', '2026-12', null)).toBeNull();
    expect(resolveMonth('2026-11', '2026-12', null)).toBe('2026-11');
  });
  it('one profile opened from "View history" still shows all its months', () => {
    expect(resolveMonth(null, '2026-12', 'p')).toBeNull();
    expect(resolveMonth('2026-11', '2026-12', 'p')).toBe('2026-11');
  });
});
