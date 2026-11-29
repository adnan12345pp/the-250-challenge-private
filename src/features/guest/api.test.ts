import { describe, expect, it } from 'vitest';
import { parsePublicStats } from './api';

const base = {
  trust_name: 'Al Athariya Educational Trust',
  target_monthly_amount: 1000000,
  max_shares: 4000,
  shares_taken: 15,
  shares_remaining: 3985,
  total_participants: 5,
};

describe('parsePublicStats', () => {
  it('reads the six original keys and the new shares_paid', () => {
    expect(parsePublicStats({ ...base, shares_paid: 2 })).toEqual({ ...base, shares_paid: 2 });
  });

  it('accepts zero shares paid', () => {
    expect(parsePublicStats({ ...base, shares_paid: 0 }).shares_paid).toBe(0);
  });

  it('is tolerant: a server that does not send shares_paid yet gives null (the paid bar is hidden), not an error', () => {
    expect(parsePublicStats(base).shares_paid).toBeNull();
  });

  it.each([null, undefined, '2', -1, Number.NaN, Number.POSITIVE_INFINITY, {}, []])('treats %j as "not available"', (value) => {
    expect(parsePublicStats({ ...base, shares_paid: value }).shares_paid).toBeNull();
  });

  it('ignores keys it does not know', () => {
    expect(parsePublicStats({ ...base, shares_paid: 1, something_new: 'x' })).toEqual({ ...base, shares_paid: 1 });
  });

  it('still refuses a response without the base keys', () => {
    expect(() => parsePublicStats(null)).toThrow();
    expect(() => parsePublicStats([])).toThrow();
    expect(() => parsePublicStats({ ...base, max_shares: 0 })).toThrow();
    expect(() => parsePublicStats({ ...base, shares_taken: 'x' })).toThrow();
    expect(() => parsePublicStats({ shares_paid: 2 })).toThrow();
  });
});
