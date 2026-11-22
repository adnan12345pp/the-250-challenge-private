import { describe, expect, it } from 'vitest';
import { formatDateIST, formatDateTimeIST, formatPhone, initials } from './format';

describe('formatDateTimeIST', () => {
  it('shows the Asia/Kolkata clock, not UTC', () => {
    // 10:10 UTC is 15:40 in IST
    const text = formatDateTimeIST('2026-11-21T10:10:00Z');
    expect(text).toMatch(/21 Nov 2026/);
    expect(text).toMatch(/3:40/);
    expect(text).toMatch(/pm/i);
  });

  it('rolls the date over at IST midnight (18:30 UTC)', () => {
    expect(formatDateTimeIST('2026-11-30T18:45:00Z')).toMatch(/1 Dec 2026/);
    expect(formatDateTimeIST('2026-11-30T18:15:00Z')).toMatch(/30 Nov 2026/);
  });

  it('gives a dash for missing or invalid input', () => {
    expect(formatDateTimeIST(null)).toBe('—');
    expect(formatDateTimeIST('not a date')).toBe('—');
  });
});

describe('formatDateIST', () => {
  it('formats a plain date without shifting the day', () => {
    expect(formatDateIST('2026-11-10')).toMatch(/10 Nov 2026/);
  });

  it('gives a dash for missing or invalid input', () => {
    expect(formatDateIST(null)).toBe('—');
    expect(formatDateIST('x')).toBe('—');
  });
});

describe('formatPhone', () => {
  it('groups an Indian number', () => {
    expect(formatPhone('+919876540001')).toBe('+91 98765 40001');
    expect(formatPhone('919876540001')).toBe('+91 98765 40001');
  });

  it('leaves other shapes as stored and dashes a missing number', () => {
    expect(formatPhone('12345')).toBe('12345');
    expect(formatPhone(null)).toBe('—');
    expect(formatPhone('  ')).toBe('—');
  });
});

describe('initials', () => {
  it('uses the first and last word', () => {
    expect(initials('Amina Khan')).toBe('AK');
    expect(initials('Mohammad Tariq Qureshi')).toBe('MQ');
    expect(initials('bilal')).toBe('B');
    expect(initials('   ')).toBe('?');
  });
});
