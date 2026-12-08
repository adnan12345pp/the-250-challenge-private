import { createElement } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router';
import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import { BackButton } from './BackButton';

// Every screen's source. Admin screens are included: none of them may grow a text back link either.
const sources = import.meta.glob('../../features/**/*.tsx', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;
const files = Object.entries(sources).map(([path, source]) => ({ name: path.split('/').pop() ?? path, source }));

describe('BackButton', () => {
  const html = renderToStaticMarkup(
    createElement(MemoryRouter, null, createElement(BackButton, { to: '/settings', label: 'Back to settings' })),
  );

  it('is a link to the given place, named only by its aria-label', () => {
    expect(html).toMatch(/^<a [^>]*>.*<\/a>$/);
    expect(html).toContain('href="/settings"');
    expect(html).toContain('aria-label="Back to settings"');
    expect(html).toContain('class="back-button"');
  });

  it('has no visible text, only a decorative inline arrow', () => {
    expect(html.replace(/<[^>]*>/g, '')).toBe('');
    expect(html).toContain('<svg');
    expect(html).toContain('aria-hidden="true"');
    expect(html).toContain('stroke-width="2"');
    expect(html).toContain('stroke-linecap="round"');
  });
});

// where each back control goes, and what it is called (the same names the text links had)
const BACK_CONTROLS: Record<string, string[]> = {
  'Settings.tsx': ['to={back} label={copy.settings.back}'],
  'EditProfile.tsx': ['to={backTo} label={copy.profile.back}'],
  'AddMember.tsx': ['to={backTo} label={copy.addMember.back}'],
  'PaymentHistoryPage.tsx': ['to="/settings" label={text.back}'],
  'ChangePasswordPage.tsx': ['to={backTo} label={copy.auth.changePassword.back}'],
  'ForgotPasswordPage.tsx': ['to="/login" label={copy.auth.forgot.toLogin}', 'to="/login" label={copy.auth.forgot.toLogin}'],
  'InfoPage.tsx': ['to={home} label={copy.pages.backHome}'],
  'InstructionsPage.tsx': ['to={back} label={backLabel}'],
};

describe('every back control is the shared one', () => {
  it('is used on these screens, with these destinations and names, and self-closing (no text inside)', () => {
    const used: Record<string, string[]> = {};
    for (const { name, source } of files) {
      const all = source.match(/<BackButton\b[^>]*>/g);
      if (!all) continue;
      used[name] = all.map((tag) => {
        expect(tag.endsWith('/>')).toBe(true);
        return tag.slice('<BackButton '.length, -2).trim();
      });
    }
    expect(used).toEqual(BACK_CONTROLS);
  });

  it('sits in the shared header bar with the page title, on every screen that has one', () => {
    for (const { name, source } of files) {
      if (!BACK_CONTROLS[name]) continue;
      const rows = source.match(/<header className="page-header">\s*<BackButton [^>]*\/>\s*<h1 [^>]*className="page-header__title"/g);
      expect(rows?.length, name).toBe(BACK_CONTROLS[name]?.length);
    }
  });

  it('leaves no arrow-character link and no "Back to ..." text link anywhere', () => {
    for (const { name, source } of files) {
      expect(source, name).not.toContain('←');
      // a back name written between tags would be visible text
      expect(source, name).not.toMatch(/>\s*\{(copy\.[\w.]*|text)\.(back|backHome)\}\s*</);
      expect(source, name).not.toMatch(/>\s*\{copy\.auth\.forgot\.toLogin\}\s*</);
    }
  });

  it('keeps the names the text links had, and the home destination follows the visitor', () => {
    expect([copy.settings.back, copy.profile.back, copy.addMember.back, copy.paymentHistory.back, copy.auth.changePassword.back]).toEqual([
      'Back to dashboard',
      'Back to settings',
      'Back to settings',
      'Back to settings',
      'Back to settings',
    ]);
    expect(copy.pages.backHome).toBe('Back to home');
    expect(copy.auth.forgot.toLogin).toBe('Back to log in');
    const infoPage = files.find((file) => file.name === 'InfoPage.tsx')?.source ?? '';
    expect(infoPage).toContain('const home = useHomePath();');
    for (const { name, source } of files) expect(source, name).not.toContain('history.back(');
  });
});
