import { describe, expect, it } from 'vitest';
import { authStep, classifyCoreError, parseCoreResult, parseOverride } from './release';

describe('classifyCoreError', () => {
  it('maps every refusal code of release_login_core', () => {
    expect(classifyCoreError({ hint: 'invalid_profile_id' })).toEqual({ status: 400, error: 'invalid_profile_id' });
    expect(classifyCoreError({ hint: 'profile_not_found' })).toEqual({ status: 404, error: 'profile_not_found' });
    expect(classifyCoreError({ hint: 'profile_has_no_login' })).toEqual({ status: 409, error: 'profile_has_no_login' });
    expect(classifyCoreError({ hint: 'pending_claim' })).toEqual({ status: 409, error: 'pending_claim' });
    expect(classifyCoreError({ hint: 'needs_override' })).toEqual({ status: 409, error: 'needs_override' });
  });

  it('treats anything else as a server failure', () => {
    expect(classifyCoreError({ message: 'boom' })).toEqual({ status: 500, error: 'release_failed' });
    expect(classifyCoreError({ hint: 42 })).toEqual({ status: 500, error: 'release_failed' });
    expect(classifyCoreError(null)).toEqual({ status: 500, error: 'release_failed' });
    expect(classifyCoreError(undefined)).toEqual({ status: 500, error: 'release_failed' });
  });
});

describe('parseOverride', () => {
  it('is true only for the boolean true', () => {
    expect(parseOverride({ override: true })).toBe(true);
    expect(parseOverride({ override: 'true' })).toBe(false);
    expect(parseOverride({ override: 1 })).toBe(false);
    expect(parseOverride({})).toBe(false);
    expect(parseOverride(null)).toBe(false);
    expect(parseOverride('x')).toBe(false);
  });
});

describe('parseCoreResult', () => {
  const account = '11111111-1111-4111-8111-111111111111';

  it('reads a release and an already-released answer', () => {
    expect(parseCoreResult({ success: true, status: 'RELEASED', account_id: account, released_profiles: 2, freed_shares: 5 })).toEqual({
      status: 'RELEASED',
      accountId: account,
      releasedProfiles: 2,
      freedShares: 5,
    });
    expect(parseCoreResult({ status: 'ALREADY_RELEASED', account_id: account })?.releasedProfiles).toBe(0);
  });

  it('rejects other shapes', () => {
    expect(parseCoreResult(null)).toBeNull();
    expect(parseCoreResult({ status: 'WHAT', account_id: account })).toBeNull();
    expect(parseCoreResult({ status: 'RELEASED', account_id: 'not-a-uuid' })).toBeNull();
    expect(parseCoreResult({ status: 'RELEASED' })).toBeNull();
  });
});

describe('authStep (retry safety)', () => {
  it('closes a live login', () => {
    expect(authStep({ deleted_at: null }, false)).toBe('close');
    expect(authStep({}, false)).toBe('close');
  });

  it('does nothing when the login is already closed or gone, so a retry completes cleanly', () => {
    expect(authStep({ deleted_at: '2026-11-22T10:00:00Z' }, false)).toBe('already_closed');
    expect(authStep(null, true)).toBe('already_closed');
  });
});
