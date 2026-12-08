import { describe, expect, it } from 'vitest';
import { copy } from '../content/copy';
import { officePhonesText, splitAtPhone } from './officePhones';

const { officeLabel, officePhones, officeJoiner } = copy.auth.contact;
const sources = import.meta.glob(['../**/*.{ts,tsx}', '!../**/*.test.ts'], { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

describe('splitAtPhone', () => {
  it('gives one part more than there are placeholders', () => {
    expect(splitAtPhone('No number here.')).toEqual(['No number here.']);
    expect(splitAtPhone('Call {phone}.')).toEqual(['Call ', '.']);
    expect(splitAtPhone('{phone} or later {phone}')).toEqual(['', ' or later ', '']);
  });
});

describe('Trust office numbers', () => {
  it('are the two numbers, each link dialling exactly what is shown', () => {
    expect(officeLabel).toBe('Trust office');
    expect(officePhones.map((phone) => phone.display)).toEqual(['+91 88913 51452', '+91 97478 58438']);
    for (const phone of officePhones) {
      expect(phone.tel).toMatch(/^\+91[6-9]\d{9}$/);
      expect(phone.tel).toBe(phone.display.replace(/ /g, ''));
    }
  });

  it('read as one phrase where only a string fits', () => {
    expect(officePhonesText(officePhones, officeJoiner)).toBe('+91 88913 51452 or +91 97478 58438');
  });

  it('left no placeholder number in the app source', () => {
    expect(Object.keys(sources).length).toBeGreaterThan(20);
    for (const [file, source] of Object.entries(sources)) {
      expect(/\+91[\s-]?00000/.test(source), file).toBe(false);
    }
  });

  it('are clickable in every text that asks to call the office', () => {
    // the files that show such a text; EditProfile's field hint is a plain string
    const users = ['ContactOffice.tsx', 'CaptchaBox.tsx', 'CrashScreen.tsx', 'InfoPage.tsx', 'InstructionsContent.tsx'];
    for (const name of users) {
      const entry = Object.entries(sources).find(([file]) => file.endsWith(`/${name}`));
      expect(entry?.[1], name).toContain('<TextWithOfficePhones ');
    }
  });
});
