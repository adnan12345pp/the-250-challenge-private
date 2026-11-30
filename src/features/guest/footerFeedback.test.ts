import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import { FEEDBACK_FORM_URL } from '../../content/links';
import dashboardPage from '../dashboard/Dashboard.tsx?raw';
import infoPage from '../info/InfoPage.tsx?raw';
import footer from './GuestFooter.tsx?raw';
import guestPage from './GuestDashboard.tsx?raw';

// No DOM test setup in this project: the link is guarded by reading the source of the shared footer.
describe('the Send feedback link in the dashboards footer', () => {
  const anchor = footer.slice(footer.indexOf('<a '), footer.indexOf('</a>'));

  it('opens the outside form in a new tab, without opener or referrer', () => {
    expect(anchor).toContain('target="_blank"');
    const rel = /rel="([^"]*)"/.exec(anchor)?.[1] ?? '';
    expect(rel.split(/\s+/)).toEqual(expect.arrayContaining(['noopener', 'noreferrer']));
  });

  it('uses the one named constant for the href, never a typed URL', () => {
    expect(anchor).toContain('href={FEEDBACK_FORM_URL}');
    expect(footer).not.toMatch(/https?:\/\//);
    expect(FEEDBACK_FORM_URL).toBe('https://tally.so/r/X50k6d');
  });

  it('sends nothing about the donor: no query string, no fragment, no data appended in the footer', () => {
    expect(FEEDBACK_FORM_URL).not.toContain('?');
    expect(FEEDBACK_FORM_URL).not.toContain('#');
    expect(FEEDBACK_FORM_URL).not.toContain('&');
    expect(footer).not.toMatch(/FEEDBACK_FORM_URL\s*\+|FEEDBACK_FORM_URL\}\?|`\$\{FEEDBACK_FORM_URL/);
    expect(footer).not.toMatch(/useAuth|useProfiles|phone|profile/i);
  });

  it('has the visible text and an aria-label that says it opens in a new tab', () => {
    expect(anchor).toContain('aria-label={copy.footer.feedbackAria}');
    expect(copy.footer.feedback).toBe('Send feedback');
    expect(copy.footer.feedbackAria).toMatch(/new tab/i);
    expect(copy.footer.feedbackAria).toContain(copy.footer.feedback);
  });

  it('is in the shared footer, which is used by the guest and the signed-in dashboard only', () => {
    expect(guestPage).toContain('<GuestFooter />');
    expect(dashboardPage).toContain('<GuestFooter />');
    // the About and Privacy pages have their own footer without the link
    expect(infoPage).not.toContain('GuestFooter');
    expect(infoPage).not.toContain('FEEDBACK_FORM_URL');
  });
});

describe('the privacy page says what the feedback link does', () => {
  it('tells the reader it opens an outside form (Tally) in a new tab and that no details are sent', () => {
    const text = copy.pages.privacy.sections.flatMap((section) => section.paragraphs).join('\n');
    expect(text).toContain('“Send feedback” link opens an outside form (Tally) in a new tab');
    expect(text).toContain('does not send any of your details to it');
  });

  it('shows a current last-updated date', () => {
    expect(copy.pages.privacy.updated).toBe('Last updated: 30 November 2026');
  });
});
