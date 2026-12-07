import { describe, expect, it } from 'vitest';
import { monthlyAmount, validateCareOf, validateFullName, validateShares } from './validation';

describe('validateFullName', () => {
  it('rejects 2 characters and accepts 3', () => {
    expect(validateFullName('A')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('Al')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('Ali')).toEqual({ ok: true, value: 'Ali' });
  });

  it('counts Malayalam by code points', () => {
    expect(validateFullName('അമ')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('അമൽ').ok).toBe(true);
  });

  it('lets an unchanged saved name of 2 characters through, but not a change to another short name', () => {
    expect(validateFullName(' Al ', 'Al')).toEqual({ ok: true, value: 'Al' });
    expect(validateFullName('Jo', 'Al')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('al', 'Al')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('', '')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('Ali', 'Al')).toEqual({ ok: true, value: 'Ali' });
  });

  it('accepts 100 and rejects 101 characters', () => {
    expect(validateFullName('a'.repeat(100)).ok).toBe(true);
    expect(validateFullName('a'.repeat(101))).toEqual({ ok: false, reason: 'too_long' });
  });

  it('trims before counting', () => {
    expect(validateFullName('  Ali  ')).toEqual({ ok: true, value: 'Ali' });
    expect(validateFullName('  Al  ')).toEqual({ ok: false, reason: 'too_short' });
    expect(validateFullName('   ')).toEqual({ ok: false, reason: 'too_short' });
  });
});

describe('validateCareOf', () => {
  it('turns empty text into null', () => {
    expect(validateCareOf('')).toEqual({ ok: true, value: null });
    expect(validateCareOf('   ')).toEqual({ ok: true, value: null });
  });

  it('trims and accepts up to 100 characters', () => {
    expect(validateCareOf('  Parent  ')).toEqual({ ok: true, value: 'Parent' });
    expect(validateCareOf('a'.repeat(100)).ok).toBe(true);
    expect(validateCareOf('a'.repeat(101))).toEqual({ ok: false, reason: 'too_long' });
  });
});

describe('validateShares', () => {
  it('reports no availability when remaining is 0 or less', () => {
    expect(validateShares(1, 0)).toEqual({ ok: false, reason: 'none_available' });
    expect(validateShares(1, -3)).toEqual({ ok: false, reason: 'none_available' });
  });

  it('rejects zero, negative and fractional shares', () => {
    expect(validateShares(0, 10)).toEqual({ ok: false, reason: 'below_min' });
    expect(validateShares(-1, 10)).toEqual({ ok: false, reason: 'below_min' });
    expect(validateShares(1.5, 10)).toEqual({ ok: false, reason: 'below_min' });
  });

  it('accepts up to the remaining shares and rejects above', () => {
    expect(validateShares(1, 1)).toEqual({ ok: true });
    expect(validateShares(10, 10)).toEqual({ ok: true });
    expect(validateShares(11, 10)).toEqual({ ok: false, reason: 'above_remaining' });
  });
});

describe('monthlyAmount', () => {
  it('is 250 per share', () => {
    expect(monthlyAmount(1)).toBe(250);
    expect(monthlyAmount(4)).toBe(1000);
    expect(monthlyAmount(4000)).toBe(1000000);
  });
});
