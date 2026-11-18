import { describe, expect, it } from 'vitest';
import { TEMP_PASSWORD_ALPHABET, generateTempPassword } from './temp-password';

describe('generateTempPassword', () => {
  it('is 12 characters by default and honours a custom length', () => {
    expect(generateTempPassword()).toHaveLength(12);
    expect(generateTempPassword(16)).toHaveLength(16);
  });

  it('refuses lengths below 8', () => {
    expect(() => generateTempPassword(7)).toThrow();
  });

  it('only uses the allowed alphabet (no look-alike characters)', () => {
    for (let i = 0; i < 200; i++) {
      for (const ch of generateTempPassword()) expect(TEMP_PASSWORD_ALPHABET).toContain(ch);
    }
    for (const bad of ['0', 'O', 'o', '1', 'l', 'I']) expect(TEMP_PASSWORD_ALPHABET).not.toContain(bad);
  });

  it('always has an uppercase letter, a lowercase letter and a digit', () => {
    for (let i = 0; i < 200; i++) {
      const value = generateTempPassword();
      expect(value).toMatch(/[A-Z]/);
      expect(value).toMatch(/[a-z]/);
      expect(value).toMatch(/[0-9]/);
    }
  });

  it('is different on every call', () => {
    const values = new Set(Array.from({ length: 200 }, () => generateTempPassword()));
    expect(values.size).toBe(200);
  });
});
