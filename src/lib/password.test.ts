import { describe, expect, it } from 'vitest';
import { validatePassword } from './password';

describe('validatePassword', () => {
  it('rejects an empty password', () => {
    expect(validatePassword('')).toEqual({ ok: false, reason: 'empty' });
  });

  it('rejects 7 characters and accepts 8', () => {
    expect(validatePassword('abcdefg')).toEqual({ ok: false, reason: 'too_short' });
    expect(validatePassword('abcdefgh')).toEqual({ ok: true });
  });

  it('accepts 72 bytes and rejects 73', () => {
    expect(validatePassword('a'.repeat(72))).toEqual({ ok: true });
    expect(validatePassword('a'.repeat(73))).toEqual({ ok: false, reason: 'too_long' });
  });

  it('counts bytes, not characters, for the upper limit', () => {
    // 37 two-byte characters = 74 bytes
    expect(validatePassword('é'.repeat(37))).toEqual({ ok: false, reason: 'too_long' });
    expect(validatePassword('é'.repeat(36))).toEqual({ ok: true });
  });

  it('checks the confirmation only when one is given', () => {
    expect(validatePassword('abcdefgh', 'abcdefgx')).toEqual({ ok: false, reason: 'mismatch' });
    expect(validatePassword('abcdefgh', 'abcdefgh')).toEqual({ ok: true });
    expect(validatePassword('abcdefgh')).toEqual({ ok: true });
  });

  it('reports a short password before a mismatch', () => {
    expect(validatePassword('abc', 'xyz')).toEqual({ ok: false, reason: 'too_short' });
  });
});
