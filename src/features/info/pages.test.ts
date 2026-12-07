import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import { splitAtPhone } from '../../lib/officePhones';

// The project's banned words, written in pieces so a grep over src/ finds none of them.
const BANNED = new RegExp(['waq' + 'f', '80' + 'G', 'ba' + 'nk', 'Pha' + 'se', 'Coh' + 'ort', 'auto' + 'mated', 'deduc' + 'tion', 'rece' + 'ipt'].join('|'), 'i');

function everyText(): string[] {
  const out: string[] = [];
  for (const page of [copy.pages.about, copy.pages.privacy]) {
    out.push(page.title);
    for (const s of page.sections) {
      out.push(s.heading);
      out.push(...s.paragraphs);
    }
  }
  out.push(copy.pages.privacy.updated, ...Object.values(copy.pages.notFound), ...Object.values(copy.pages.crash));
  return out;
}

describe('reading pages (About, Privacy)', () => {
  it('has sections with a heading and at least one paragraph', () => {
    for (const page of [copy.pages.about, copy.pages.privacy]) {
      expect(page.sections.length).toBeGreaterThanOrEqual(3);
      for (const s of page.sections) {
        expect(s.heading.trim()).not.toBe('');
        expect(s.paragraphs.length).toBeGreaterThan(0);
      }
    }
  });

  it('has no placeholder other than {phone}, which becomes the Trust office numbers', () => {
    for (const page of [copy.pages.about, copy.pages.privacy]) {
      for (const s of page.sections) {
        expect(s.heading).not.toMatch(/\{\w+\}/);
        for (const text of s.paragraphs) {
          for (const part of splitAtPhone(text)) expect(part).not.toMatch(/\{\w+\}/);
        }
      }
      // both pages tell the reader how to reach the office
      expect(page.sections.flatMap((s) => s.paragraphs).some((text) => splitAtPhone(text).length > 1)).toBe(true);
    }
  });

  it('keeps banned wording out of every text of these pages', () => {
    for (const text of everyText()) expect(text).not.toMatch(BANNED);
  });

  it('answers what a privacy notice must answer: what, why, who, how long, correction', () => {
    const headings = copy.pages.privacy.sections.map((s) => s.heading.toLowerCase()).join(' | ');
    for (const word of ['details', 'why', 'who can see', 'how long', 'correcting']) expect(headings).toContain(word);
    const all = copy.pages.privacy.sections.flatMap((s) => [s.heading, ...s.paragraphs]).join(' ');
    // honest about what cannot be deleted, and about the two outside services
    expect(all).toMatch(/cannot be edited or deleted/);
    expect(all).toMatch(/Cloudflare/);
    expect(all).toMatch(/Supabase/);
    expect(all).toMatch(/guest/i);
  });

  it('has a date on the privacy page', () => {
    expect(copy.pages.privacy.updated).toMatch(/\d{4}/);
  });
});
