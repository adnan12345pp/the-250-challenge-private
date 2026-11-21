import { describe, expect, it } from 'vitest';
import { formatNumber, formatRupees, formatShares, percentOf } from './format';

describe('formatShares', () => {
  it('uses the singular for one share only', () => {
    expect(formatShares(1)).toBe('1 share');
    expect(formatShares(2)).toBe('2 shares');
    expect(formatShares(1234)).toBe('1,234 shares');
  });
});

describe('formatNumber (en-IN)', () => {
  it('groups thousands', () => {
    expect(formatNumber(4000)).toBe('4,000');
  });

  it('uses Indian grouping for lakhs and crores', () => {
    expect(formatNumber(100000)).toBe('1,00,000');
    expect(formatNumber(1234567)).toBe('12,34,567');
  });

  it('formats zero', () => {
    expect(formatNumber(0)).toBe('0');
  });
});

describe('formatRupees', () => {
  it('prefixes the rupee sign', () => {
    expect(formatRupees(250)).toBe('₹250');
    expect(formatRupees(100000)).toBe('₹1,00,000');
  });
});

describe('percentOf', () => {
  it('rounds to a whole percentage', () => {
    expect(percentOf(3120, 4000)).toBe(78);
    expect(percentOf(1, 3)).toBe(33);
  });

  it('handles the ends of the range', () => {
    expect(percentOf(0, 4000)).toBe(0);
    expect(percentOf(4000, 4000)).toBe(100);
  });

  it('clamps above 100 and below 0', () => {
    expect(percentOf(5000, 4000)).toBe(100);
    expect(percentOf(-5, 4000)).toBe(0);
  });

  it('returns 0 when the total is not positive', () => {
    expect(percentOf(10, 0)).toBe(0);
    expect(percentOf(10, -4)).toBe(0);
  });
});
