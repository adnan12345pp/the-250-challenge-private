import { describe, expect, it } from 'vitest';
import { copy } from '../content/copy';
import { passwordErrorMessage, passwordHint } from '../features/auth/passwordMessage';
import {
  MIN_PASSWORD_LENGTH_ADMIN,
  MIN_PASSWORD_LENGTH_DONOR,
  isCommonPassword,
  minPasswordLength,
  validatePassword,
} from './password';

const PHONE = '+919847123456';
const common = { ok: false, reason: 'common' };
const tooShort = { ok: false, reason: 'too_short' };

describe('validatePassword: length', () => {
  it('rejects an empty password', () => {
    expect(validatePassword('')).toEqual({ ok: false, reason: 'empty' });
  });

  it('donor: rejects 5 characters and accepts 6', () => {
    expect(validatePassword('abcde')).toEqual(tooShort);
    expect(validatePassword('abcdef1')).toEqual({ ok: true });
    expect(validatePassword('mango7')).toEqual({ ok: true });
    expect(validatePassword('mango7', undefined, { role: 'donor' })).toEqual({ ok: true });
  });

  it('admin: rejects 9 characters and accepts 10', () => {
    expect(validatePassword('mango7pie', undefined, { role: 'admin' })).toEqual(tooShort);
    expect(validatePassword('mango7pies', undefined, { role: 'admin' })).toEqual({ ok: true });
  });

  it('a donor password of 6 to 9 characters is too short for the admin', () => {
    expect(validatePassword('mango7', undefined, { role: 'admin' })).toEqual(tooShort);
  });

  it('exposes the two minimums', () => {
    expect(MIN_PASSWORD_LENGTH_DONOR).toBe(6);
    expect(MIN_PASSWORD_LENGTH_ADMIN).toBe(10);
    expect(minPasswordLength()).toBe(6);
    expect(minPasswordLength('donor')).toBe(6);
    expect(minPasswordLength('admin')).toBe(10);
  });

  it('counts characters, not bytes, for the minimum', () => {
    expect(validatePassword('éàéàéà')).toEqual({ ok: true });
    expect(validatePassword('éàéàé')).toEqual(tooShort);
  });

  it('accepts 72 bytes and rejects 73', () => {
    expect(validatePassword('ab'.repeat(36))).toEqual({ ok: true });
    expect(validatePassword('ab'.repeat(36) + 'c')).toEqual({ ok: false, reason: 'too_long' });
  });

  it('counts bytes, not characters, for the upper limit', () => {
    // 37 two-byte characters = 74 bytes
    expect(validatePassword('é'.repeat(37))).toEqual({ ok: false, reason: 'too_long' });
    expect(validatePassword('éà'.repeat(18))).toEqual({ ok: true });
  });
});

describe('validatePassword: confirmation and order', () => {
  it('checks the confirmation only when one is given', () => {
    expect(validatePassword('mango7', 'mango8')).toEqual({ ok: false, reason: 'mismatch' });
    expect(validatePassword('mango7', 'mango7')).toEqual({ ok: true });
    expect(validatePassword('mango7')).toEqual({ ok: true });
  });

  it('reports a short password before a mismatch', () => {
    expect(validatePassword('abc', 'xyz')).toEqual(tooShort);
  });

  it('reports a common password before a mismatch', () => {
    expect(validatePassword('123456', '654321')).toEqual(common);
  });

  it('reports a short password before a common one', () => {
    expect(validatePassword('12345')).toEqual(tooShort);
    expect(validatePassword('123456', undefined, { role: 'admin' })).toEqual(tooShort);
  });
});

describe('common passwords: the listed words', () => {
  it.each(['000000', '111111', '123456', '654321', '123123', '112233', '121212', 'password', 'qwerty'])('%s is refused', (word) => {
    expect(validatePassword(word)).toEqual(common);
  });

  it.each(['Password', 'PASSWORD', 'Qwerty', 'QWERTY', 'pAsSwOrD'])('%s is refused whatever its case', (word) => {
    expect(validatePassword(word)).toEqual(common);
  });

  it('refuses only the whole word, not a longer password that contains it', () => {
    expect(validatePassword('password1')).toEqual({ ok: true });
    expect(validatePassword('qwerty7')).toEqual({ ok: true });
    expect(validatePassword('my-password')).toEqual({ ok: true });
  });
});

describe('common passwords: one character repeated', () => {
  it.each(['111111', 'aaaaaa', 'zzzzzzz', 'AAAAAA', 'AaAaAa', '99999999', '!!!!!!', 'éééééé'])('%s is refused', (word) => {
    expect(validatePassword(word)).toEqual(common);
  });

  it('is refused for the admin as well (10 repeated characters)', () => {
    expect(validatePassword('aaaaaaaaaa', undefined, { role: 'admin' })).toEqual(common);
  });

  it.each(['aaaaab', '111112', 'abab12', 'a1a1a1'])('%s is not a repeat', (word) => {
    expect(validatePassword(word)).toEqual({ ok: true });
  });
});

describe('common passwords: digit-only runs of 6 or more', () => {
  it.each(['123456', '1234567', '12345678', '123456789', '234567', '456789', '012345'])('%s (ascending) is refused', (word) => {
    expect(validatePassword(word)).toEqual(common);
  });

  it.each(['654321', '7654321', '87654321', '987654321', '765432', '543210'])('%s (descending) is refused', (word) => {
    expect(validatePassword(word)).toEqual(common);
  });

  it('a run may pass the end of the digits: 1234567890, 7890123', () => {
    expect(validatePassword('1234567890')).toEqual(common);
    expect(validatePassword('1234567890', undefined, { role: 'admin' })).toEqual(common);
    expect(validatePassword('7890123')).toEqual(common);
  });

  it.each(['123457', '135791', '123465', '121212x', '12345a', '1234 56', '246810', '162534'])('%s is not a run', (word) => {
    expect(validatePassword(word)).toEqual({ ok: true });
  });

  it('five digits are too short, not a run', () => {
    expect(validatePassword('12345')).toEqual(tooShort);
  });
});

describe('common passwords: the own phone number', () => {
  const withPhone = { phone: PHONE };

  it.each([
    '9847123456',
    '919847123456',
    '+919847123456',
    '09847123456',
    '98471 23456',
    '+91 98471 23456',
    '98471-23456',
    '9847123456x',
    'x9847123456',
    'my9847123456pass',
  ])('%s is refused', (word) => {
    expect(validatePassword(word, undefined, withPhone)).toEqual(common);
  });

  it('is refused for the admin as well', () => {
    expect(validatePassword('9847123456', undefined, { role: 'admin', phone: PHONE })).toEqual(common);
  });

  it('is recognised however the phone is given', () => {
    for (const phone of ['+919847123456', '919847123456', '9847123456', '09847123456', '+91 98471 23456']) {
      expect(validatePassword('9847123456', undefined, { phone })).toEqual(common);
    }
  });

  it('is accepted when it is another number, or when no phone is known', () => {
    expect(validatePassword('9847123457', undefined, withPhone)).toEqual({ ok: true });
    expect(validatePassword('9847123456')).toEqual({ ok: true });
    expect(validatePassword('9847123456', undefined, { phone: null })).toEqual({ ok: true });
    expect(validatePassword('9847123456', undefined, { phone: '' })).toEqual({ ok: true });
    expect(validatePassword('9847123456', undefined, { phone: '98471' })).toEqual({ ok: true });
  });

  it('does not refuse a password that has only part of the number', () => {
    expect(validatePassword('98471x23456', undefined, withPhone)).toEqual({ ok: true });
    expect(validatePassword('987654321', undefined, withPhone)).toEqual(common); // a run, not the phone
    expect(validatePassword('8471234569', undefined, withPhone)).toEqual({ ok: true });
  });
});

describe('isCommonPassword', () => {
  it('is false for ordinary passwords', () => {
    for (const word of ['mango7', 'Tr3e-house', 'abc123', 'Mango2026', 'sunrise']) {
      expect(isCommonPassword(word)).toBe(false);
    }
  });
});

describe('texts', () => {
  it('say the same numbers as the constants', () => {
    expect(copy.auth.common.passwordHint).toContain(String(MIN_PASSWORD_LENGTH_DONOR));
    expect(copy.auth.validation.passwordTooShort).toContain(String(MIN_PASSWORD_LENGTH_DONOR));
    expect(copy.auth.errors.weakPassword).toContain(String(MIN_PASSWORD_LENGTH_DONOR));
    expect(copy.auth.common.passwordHintAdmin).toContain(String(MIN_PASSWORD_LENGTH_ADMIN));
    expect(copy.auth.validation.passwordTooShortAdmin).toContain(String(MIN_PASSWORD_LENGTH_ADMIN));
  });

  it('the common-password message is the one the Trust asked for', () => {
    expect(copy.auth.validation.passwordCommon).toBe('Please choose a less common password.');
  });

  it('passwordErrorMessage picks the text by reason and role', () => {
    expect(passwordErrorMessage('too_short')).toBe(copy.auth.validation.passwordTooShort);
    expect(passwordErrorMessage('too_short', 'donor')).toBe(copy.auth.validation.passwordTooShort);
    expect(passwordErrorMessage('too_short', 'admin')).toBe(copy.auth.validation.passwordTooShortAdmin);
    expect(passwordErrorMessage('common', 'admin')).toBe(copy.auth.validation.passwordCommon);
    expect(passwordErrorMessage('empty')).toBe(copy.auth.validation.passwordEmpty);
    expect(passwordErrorMessage('too_long')).toBe(copy.auth.validation.passwordTooLong);
    expect(passwordErrorMessage('mismatch')).toBe(copy.auth.validation.passwordMismatch);
  });

  it('passwordHint picks the text by role', () => {
    expect(passwordHint()).toBe(copy.auth.common.passwordHint);
    expect(passwordHint('admin')).toBe(copy.auth.common.passwordHintAdmin);
  });
});
