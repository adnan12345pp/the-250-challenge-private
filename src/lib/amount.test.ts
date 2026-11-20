import { describe, expect, it } from 'vitest';
import { MAX_AMOUNT, MIN_AMOUNT, QUICK_AMOUNTS, parseAmount } from './amount';

describe('parseAmount', () => {
  it('has a minimum of 1 rupee', () => {
    expect(MIN_AMOUNT).toBe(1);
  });

  it('accepts 1 (the minimum)', () => {
    expect(parseAmount('1')).toEqual({ ok: true, rupees: 1 });
  });

  it('accepts 10', () => {
    expect(parseAmount('10')).toEqual({ ok: true, rupees: 10 });
  });

  it('rejects 10.5 as not a whole number', () => {
    expect(parseAmount('10.5')).toEqual({ ok: false, reason: 'not_whole' });
  });

  it('rejects text', () => {
    expect(parseAmount('abc')).toEqual({ ok: false, reason: 'not_whole' });
  });

  it('accepts 100000 (the maximum)', () => {
    expect(parseAmount('100000')).toEqual({ ok: true, rupees: 100000 });
  });

  it('rejects 100001 as too high', () => {
    expect(parseAmount('100001')).toEqual({ ok: false, reason: 'too_high' });
  });

  it('reports an empty value as empty', () => {
    expect(parseAmount('')).toEqual({ ok: false, reason: 'empty' });
    expect(parseAmount('   ')).toEqual({ ok: false, reason: 'empty' });
  });

  it('trims surrounding spaces', () => {
    expect(parseAmount('  50 ')).toEqual({ ok: true, rupees: 50 });
  });

  it('rejects 0 as too low', () => {
    expect(parseAmount('0')).toEqual({ ok: false, reason: 'too_low' });
  });

  it('rejects negative and exponent forms as not whole numbers', () => {
    expect(parseAmount('-10')).toEqual({ ok: false, reason: 'not_whole' });
    expect(parseAmount('1e3')).toEqual({ ok: false, reason: 'not_whole' });
  });

  it('rejects a very long number as too high', () => {
    expect(parseAmount('12345678901234567890')).toEqual({ ok: false, reason: 'too_high' });
  });

  it('keeps every quick amount inside the allowed range', () => {
    for (const amount of QUICK_AMOUNTS) {
      expect(amount).toBeGreaterThanOrEqual(MIN_AMOUNT);
      expect(amount).toBeLessThanOrEqual(MAX_AMOUNT);
      expect(parseAmount(String(amount))).toEqual({ ok: true, rupees: amount });
    }
  });
});
