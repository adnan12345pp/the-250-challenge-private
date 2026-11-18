import { describe, expect, it } from 'vitest';
import { e164FromAuthPhone, formatPhoneDisplay, normalizeIndianPhone } from './phone';

describe('normalizeIndianPhone', () => {
  it.each([
    '9876543210',
    '+919876543210',
    '09876543210',
    '+91 98765 43210',
    '98765-43210',
    '(98765) 43210',
    '  9876543210  ',
  ])('accepts %s', (input) => {
    expect(normalizeIndianPhone(input)).toEqual({ ok: true, e164: '+919876543210' });
  });

  it.each([
    ['5876543210', 'starts with 5'],
    ['987654321', '9 digits'],
    ['98765432101', '11 digits'],
    ['919876543210', '91 prefix without plus'],
    ['+910987654321', 'starts with 0 after +91'],
    ['0091 9876543210', 'double zero prefix'],
    ['98765abcde', 'letters'],
    ['+9198765432', 'too short after +91'],
  ])('rejects %s (%s)', (input) => {
    expect(normalizeIndianPhone(input)).toEqual({ ok: false, reason: 'invalid' });
  });

  it('reports empty and whitespace-only input as empty', () => {
    expect(normalizeIndianPhone('')).toEqual({ ok: false, reason: 'empty' });
    expect(normalizeIndianPhone('   ')).toEqual({ ok: false, reason: 'empty' });
  });

  it('accepts every valid first digit 6-9', () => {
    for (const first of ['6', '7', '8', '9']) {
      expect(normalizeIndianPhone(`${first}123456789`)).toEqual({ ok: true, e164: `+91${first}123456789` });
    }
  });
});

describe('e164FromAuthPhone', () => {
  it('adds the plus that the auth server drops', () => {
    expect(e164FromAuthPhone('919000000001')).toBe('+919000000001');
  });

  it('keeps a number that already has the plus', () => {
    expect(e164FromAuthPhone('+919000000001')).toBe('+919000000001');
  });

  it('returns null for missing values', () => {
    expect(e164FromAuthPhone(null)).toBeNull();
    expect(e164FromAuthPhone(undefined)).toBeNull();
    expect(e164FromAuthPhone('  ')).toBeNull();
  });
});

describe('formatPhoneDisplay', () => {
  it('groups an Indian number', () => {
    expect(formatPhoneDisplay('+919876543210')).toBe('+91 98765 43210');
  });

  it('returns other text unchanged', () => {
    expect(formatPhoneDisplay('12345')).toBe('12345');
  });
});
