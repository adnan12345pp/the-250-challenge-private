import { describe, expect, it } from 'vitest';
import { parseFlag } from './flags';

describe('parseFlag', () => {
  it.each(['true', 'TRUE', ' True ', '1', 'yes', 'on'])('treats %s as on', (value) => {
    expect(parseFlag(value)).toBe(true);
  });

  it.each(['false', '0', 'no', 'off', '', '   ', 'maybe', 'truee'])('treats %s as off', (value) => {
    expect(parseFlag(value)).toBe(false);
  });

  it('treats a missing value as off', () => {
    expect(parseFlag(undefined)).toBe(false);
    expect(parseFlag(null)).toBe(false);
  });
});
