import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import dashboardPage from '../dashboard/Dashboard.tsx?raw';
import profileView from '../dashboard/ProfileView.tsx?raw';
import guestPage from './GuestDashboard.tsx?raw';
import progressCard from './ProgressCard.tsx?raw';
import statCards from './StatCards.tsx?raw';
import statsSection from './PublicStatsSection.tsx?raw';

// No DOM test setup in this project: the wiring is guarded by reading the source.
describe('campaign stats on the donor dashboard and the guest page', () => {
  it('the donor dashboard shows the stats ABOVE the pay card (under the status card), with the paid bar, and the About/Privacy footer', () => {
    // the stats are passed into ProfileView, which draws them between StatusCard and PayCard (mock order)
    expect(dashboardPage).toContain('between={<PublicStatsView stats={stats} withPaid />}');
    expect(dashboardPage).toContain('const stats = usePublicStats();');
    expect(dashboardPage.indexOf('<ProfileSwitcher')).toBeLessThan(dashboardPage.indexOf('<ProfileView'));
    expect(dashboardPage).toContain('<GuestFooter />');
    expect(dashboardPage.indexOf('<GuestFooter />')).toBeGreaterThan(dashboardPage.indexOf('<main'));
    const order = profileView.indexOf('<StatusCard status={status} />');
    expect(order).toBeGreaterThan(-1);
    expect(profileView.indexOf('{between}', order)).toBeGreaterThan(order);
    expect(profileView.indexOf('<PayCard', order)).toBeGreaterThan(profileView.indexOf('{between}', order));
    // drawn only with the loaded status card: under the skeleton they would jump when its notices change the height
    expect(profileView.match(/\{between\}/g)?.length).toBe(1);
  });

  it('the guest page uses the same section without the paid bar', () => {
    expect(guestPage).toContain('<PublicStatsSection />');
    expect(guestPage).not.toContain('withPaid');
    // the inline loading and error blocks moved into the section
    expect(guestPage).not.toContain('guest-skeleton');
  });

  it('the stat components import their own stylesheet (stats.css), not the guest page one', () => {
    // CSS content cannot be read in unit tests (vitest returns an empty string for ?raw css): the rules are checked in the browser
    expect(statCards).toContain("import './stats.css'");
    expect(progressCard).toContain("import './stats.css'");
    expect(statCards).not.toContain('guest.css');
    expect(progressCard).not.toContain('guest.css');
  });

  it('the loading placeholder is the same markup as the loaded stats (same heights by construction)', () => {
    expect(statsSection).toContain('<StatCards stats={SKELETON_STATS} skeleton />');
    expect(statsSection).toContain('<ProgressCard stats={SKELETON_STATS} withPaid={withPaid} skeleton />');
    expect(statCards).toContain('is-skeleton');
    expect(progressCard).toContain('is-skeleton');
  });

  it('the paid bar only shows when the donor page asks for it and the server sent the figure', () => {
    expect(progressCard).toContain('const paid = withPaid ?');
    expect(progressCard).toContain('{paid !== null && (');
  });

  it('has plain copy for the paid bar and no personal data in it', () => {
    expect(copy.progress.paid).toBe('Paid this month {paid} / {max} ({percent}%)');
    expect(copy.progress.paidAria).toBe('Shares paid this month');
  });
});
