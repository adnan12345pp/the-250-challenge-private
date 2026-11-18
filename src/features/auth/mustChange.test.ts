import { describe, expect, it } from 'vitest';
import { mustChangePassword } from './mustChange';

describe('mustChangePassword', () => {
  it('is true only when the flag is exactly true', () => {
    expect(mustChangePassword({ user_metadata: { must_change_password: true } })).toBe(true);
  });

  it('is false when the flag is false, missing or another type', () => {
    expect(mustChangePassword({ user_metadata: { must_change_password: false } })).toBe(false);
    expect(mustChangePassword({ user_metadata: {} })).toBe(false);
    expect(mustChangePassword({ user_metadata: { must_change_password: 'true' } })).toBe(false);
    expect(mustChangePassword({ user_metadata: null })).toBe(false);
    expect(mustChangePassword({})).toBe(false);
  });

  it('is false without a user', () => {
    expect(mustChangePassword(null)).toBe(false);
    expect(mustChangePassword(undefined)).toBe(false);
  });
});
