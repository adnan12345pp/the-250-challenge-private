import { describe, expect, it, vi } from 'vitest';
import { copy } from '../../content/copy';
import changePassword from '../auth/ChangePasswordPage.tsx?raw';
import dashboard from '../dashboard/Dashboard.tsx?raw';
import statusCard from '../dashboard/StatusCard.tsx?raw';
import { changeSharesPath } from '../dashboard/status';
import settingsProfile from './SettingsProfile.tsx?raw';
import { SHARES_ANCHOR, scrollToShares, wantsSharesCard } from './anchor';

// No DOM test setup in this project: the entry points are guarded by reading the source and by pure helpers.
describe('header entry: a gear icon and the text "Settings"', () => {
  it('shows an inline SVG gear (decorative) next to the visible text, as a full-size link', () => {
    expect(dashboard).toContain('<GearIcon />');
    expect(dashboard).toContain('<span>{copy.dashboard.settingsLink}</span>');
    expect(dashboard).toContain('dash-header__settings');
    expect(copy.dashboard.settingsLink).toBe('Settings');
  });
});

describe('"Change shares" on the status card', () => {
  it('opens Settings at that member\'s share card', () => {
    expect(changeSharesPath('abc')).toBe('/settings?p=abc#shares');
    expect(changeSharesPath('a b')).toBe('/settings?p=a%20b#shares');
    expect(statusCard).toContain('changeSharesPath(status.profile_id)');
    expect(statusCard).toContain('status.is_active &&');
    expect(copy.dashboard.changeShares).toBe('Change shares');
  });

  it('recognises only the shares anchor', () => {
    expect(SHARES_ANCHOR).toBe('shares');
    expect(wantsSharesCard('#shares')).toBe(true);
    expect(wantsSharesCard('')).toBe(false);
    expect(wantsSharesCard('#other')).toBe(false);
  });

  it('scrolls the card into view when it exists, and reports when it does not (not drawn yet)', () => {
    const scrollIntoView = vi.fn();
    expect(scrollToShares({ getElementById: (id: string) => (id === 'shares' ? ({ scrollIntoView } as unknown as HTMLElement) : null) })).toBe(true);
    expect(scrollIntoView).toHaveBeenCalledTimes(1);
    expect(scrollToShares({ getElementById: () => null })).toBe(false);
  });

  it('Settings scrolls once, only after the status has loaded (the card is drawn), and not again after a save', () => {
    expect(settingsProfile).toContain("state.status !== 'ready'");
    expect(settingsProfile).toContain('scrolled.current = scrollToShares();');
    expect(settingsProfile).toContain('if (scrolled.current ||');
  });
});

describe('Change password for donors', () => {
  it('is reachable from Settings and has a Back link only in the voluntary flow; the forced flow keeps its texts and redirect', () => {
    expect(changePassword).toContain('const forced = mustChangePassword(auth.user);');
    expect(changePassword).toContain('{!forced && (');
    expect(changePassword).toContain('const title = forced ? copy.auth.changePassword.title : copy.auth.changePassword.voluntaryTitle;');
    expect(changePassword).toContain("if (forced) {\n      navigate(isAdmin ? '/admin' : '/dashboard', { replace: true });");
    expect(copy.auth.changePassword.title).toBe('Choose a new password');
    expect(copy.auth.changePassword.intro).toBe('Your password was reset by the Trust office. Set a new password to continue.');
    expect(copy.settings.changePasswordRow).toBe('Change password');
  });
});

describe('member wording (donor screens)', () => {
  it('uses member / Edit details, not profile', () => {
    expect(copy.profile.title).toBe('Edit details');
    expect(copy.settings.editRow).toBe('Edit details');
    expect(copy.dashboard.switcherTitle).toBe('Choose a member');
    for (const text of [copy.dashboard.switcherTitle, copy.dashboard.deactivated, copy.dashboard.noShares, copy.settings.addRowSub, copy.settings.addRowFull, copy.settings.inactiveNote, copy.settings.errors.inactive, copy.profile.saved, copy.profile.notFound, copy.addMember.intro, copy.addMember.submit, copy.addMember.limit, copy.auth.errors.maxProfiles]) {
      expect(text).not.toMatch(/profile/i);
    }
    for (const value of Object.values(copy.lifecycle)) {
      if (typeof value === 'string') expect(value).not.toMatch(/profile/i);
    }
  });
});
