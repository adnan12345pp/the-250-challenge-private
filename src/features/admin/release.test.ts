import { describe, expect, it } from 'vitest';
import { confirmState, expectedPhone, parseImpact, phoneMatches, type LoginImpact } from './impact';
import { mapReleaseFailure, parseReleaseResult } from './releaseAnswers';

function payload(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    has_login: true,
    login_phone: '+919876543101',
    login_phone_masked: '+********3101',
    login_created_at: '2026-11-20T10:00:00+00:00',
    last_sign_in_at: null,
    profiles: [
      { profile_id: 'p1', full_name: 'Squatter One', care_of: null, status: 'ACTIVE', shares: 3 },
      { profile_id: 'p2', full_name: 'Squatter Two', care_of: 'Fake', status: 'DEACTIVATED', shares: null },
    ],
    claim_counts: { PENDING: 0, VERIFIED: 0, REJECTED: 1, REVERSED: 0 },
    verified_count: 0,
    verified_total: '0.00',
    active_shares: 3,
    can_release: true,
    needs_override: false,
    ...overrides,
  };
}

function impact(overrides: Record<string, unknown> = {}): LoginImpact {
  return parseImpact(payload(overrides));
}

describe('parseImpact', () => {
  it('parses the login, its profiles, claim counts and money', () => {
    const i = impact({ verified_count: 2, verified_total: '1000.00', needs_override: true });
    expect(i.profiles).toHaveLength(2);
    expect(i.profiles[1].shares).toBeNull();
    expect(i.claim_counts.REJECTED).toBe(1);
    expect(i.verified_total).toBe(1000);
    expect(i.needs_override).toBe(true);
    expect(i.last_sign_in_at).toBeNull();
  });

  it('accepts a profile without a login', () => {
    const i = impact({ has_login: false, login_phone: null, login_phone_masked: null, profiles: [], can_release: false });
    expect(i.has_login).toBe(false);
    expect(i.profiles).toEqual([]);
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseImpact(null)).toThrow();
    expect(() => parseImpact({})).toThrow();
    expect(() => parseImpact(payload({ profiles: 'x' }))).toThrow();
    expect(() => parseImpact(payload({ profiles: [{ profile_id: 'p', full_name: 'A', status: 'GONE' }] }))).toThrow();
    expect(() => parseImpact(payload({ claim_counts: { PENDING: 'x', VERIFIED: 0, REJECTED: 0, REVERSED: 0 } }))).toThrow();
    expect(() => parseImpact(payload({ verified_count: null }))).toThrow();
  });
});

describe('phoneMatches (typed confirmation)', () => {
  it('matches the same number in any common spelling', () => {
    for (const typed of ['+919876543101', '+91 98765 43101', '919876543101', '9876543101', '98765-43101', ' 98765 43101 ']) {
      expect(phoneMatches(typed, '+919876543101')).toBe(true);
    }
  });

  it('does not match another number, a short entry or a missing number', () => {
    expect(phoneMatches('9876543102', '+919876543101')).toBe(false);
    expect(phoneMatches('3101', '+919876543101')).toBe(false);
    expect(phoneMatches('', '+919876543101')).toBe(false);
    expect(phoneMatches('9876543101', null)).toBe(false);
    expect(phoneMatches('9876543101', '12345')).toBe(false);
  });
});

describe('confirmState', () => {
  it('needs the number typed right', () => {
    expect(confirmState(impact(), null, '', false).canConfirm).toBe(false);
    expect(confirmState(impact(), null, '9876543101', false).canConfirm).toBe(true);
  });

  it('needs the override ticked only when the login has verified payments', () => {
    const money = impact({ needs_override: true, verified_count: 1, verified_total: 250 });
    expect(confirmState(money, null, '9876543101', false)).toEqual({ typedOk: true, overrideOk: false, canConfirm: false });
    expect(confirmState(money, null, '9876543101', true).canConfirm).toBe(true);
    // ticking without the number is not enough
    expect(confirmState(money, null, '', true).canConfirm).toBe(false);
  });

  it('is never possible while a claim is pending or when there is no login', () => {
    expect(confirmState(impact({ can_release: false }), null, '9876543101', true).canConfirm).toBe(false);
    expect(confirmState(impact({ has_login: false }), null, '9876543101', true).canConfirm).toBe(false);
  });

  it('uses the profile phone when the login has none', () => {
    const noPhone = impact({ login_phone: null });
    expect(expectedPhone(noPhone, '+919000000001')).toBe('+919000000001');
    expect(confirmState(noPhone, '+919000000001', '9000000001', false).canConfirm).toBe(true);
    expect(confirmState(noPhone, null, '9000000001', false).canConfirm).toBe(false);
  });
});

describe('release answers', () => {
  it('maps each Edge Function status and code', () => {
    expect(mapReleaseFailure(401, 'invalid_token')).toBe('signedOut');
    expect(mapReleaseFailure(403, 'not_admin')).toBe('notAdmin');
    expect(mapReleaseFailure(404, 'profile_not_found')).toBe('notFound');
    expect(mapReleaseFailure(409, 'pending_claim')).toBe('pendingClaim');
    expect(mapReleaseFailure(409, 'needs_override')).toBe('needsOverride');
    expect(mapReleaseFailure(409, 'profile_has_no_login')).toBe('noLogin');
    expect(mapReleaseFailure(409, null)).toBe('generic');
    expect(mapReleaseFailure(500, 'login_close_failed')).toBe('closeFailed');
    expect(mapReleaseFailure(500, 'release_failed')).toBe('server');
    expect(mapReleaseFailure(502, null)).toBe('server');
    expect(mapReleaseFailure(400, 'invalid_profile_id')).toBe('generic');
    expect(mapReleaseFailure(null, null)).toBe('network');
  });

  it('reads a release answer and refuses other shapes', () => {
    expect(parseReleaseResult({ ok: true, status: 'RELEASED', released_profiles: 2, freed_shares: 5 })).toEqual({
      status: 'RELEASED',
      releasedProfiles: 2,
      freedShares: 5,
    });
    expect(parseReleaseResult({ ok: true, status: 'ALREADY_RELEASED' }).releasedProfiles).toBe(0);
    expect(() => parseReleaseResult(null)).toThrow();
    expect(() => parseReleaseResult({ ok: false })).toThrow();
    expect(() => parseReleaseResult({ ok: true, status: 'WHAT' })).toThrow();
  });
});
