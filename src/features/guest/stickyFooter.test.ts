import { describe, expect, it } from 'vitest';
import guards from '../auth/guards.tsx?raw';
import changePassword from '../auth/ChangePasswordPage.tsx?raw';
import dashboard from '../dashboard/Dashboard.tsx?raw';
import infoPage from '../info/InfoPage.tsx?raw';
import notFound from '../info/NotFoundPage.tsx?raw';
import instructions from '../instructions/InstructionsPage.tsx?raw';
import addMember from '../settings/AddMember.tsx?raw';
import editProfile from '../settings/EditProfile.tsx?raw';
import history from '../settings/PaymentHistoryPage.tsx?raw';
import settings from '../settings/Settings.tsx?raw';
import guestDashboard from './GuestDashboard.tsx?raw';

// No DOM test setup in this project (and vitest reads CSS files as empty): the markup is guarded here, the position of
// the footer is checked in the browser.
const PAGES = { guestDashboard, dashboard, settings, editProfile, addMember, history, changePassword, infoPage, notFound, guards, instructions };

describe('the shared footer is in the same place on every page', () => {
  it.each(Object.entries(PAGES))('%s: inside a page shell, once, after the content', (_name, source) => {
    expect(source).toContain('page-shell');
    expect(source.match(/<GuestFooter \/>/g)?.length).toBe(1);
    expect(source.lastIndexOf('</main>')).toBeGreaterThan(-1);
    expect(source.indexOf('<GuestFooter />')).toBeGreaterThan(source.lastIndexOf('</main>'));
    expect(source).toMatch(/<GuestFooter \/>\s*<\/div>/);
  });

  it('About and Privacy use the shared footer, not one of their own', () => {
    expect(infoPage).not.toContain('<footer');
    expect(notFound).not.toContain('<footer');
  });

  it('pages longer than a screen keep one free while loading, so the footer is not drawn mid-screen first', () => {
    for (const source of [dashboard, settings, history]) expect(source).toContain('page-shell page-tall');
    expect(guards).toContain("const TALL_PATHS: readonly string[] = ['/dashboard', '/settings', '/settings/add-member', '/settings/history'];");
    expect(guards).toContain('<GuardLoading footer tall={TALL_PATHS.includes(pathname)} />');
  });

  it('the loading screens of the admin area and of the log-in pages have no footer, like those pages', () => {
    expect(guards.match(/<GuardLoading footer/g)?.length).toBe(1);
    expect(guards.match(/<GuardLoading \/>/g)?.length).toBe(3);
  });
});
