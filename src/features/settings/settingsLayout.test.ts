import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import accountCard from './AccountCard.tsx?raw';
import lifecycleCard from './LifecycleCard.tsx?raw';
import profileLinks from './ProfileLinks.tsx?raw';
import settings from './Settings.tsx?raw';
import settingsProfile from './SettingsProfile.tsx?raw';

// No DOM test setup in this project: the layout is guarded by reading the source.
function inOrder(source: string, markers: string[]) {
  const positions = markers.map((marker) => source.indexOf(marker));
  for (const position of positions) expect(position).toBeGreaterThan(-1);
  expect([...positions].sort((a, b) => a - b)).toEqual(positions);
}

describe('Settings layout (top to bottom)', () => {
  it('member chooser, the chosen member section, Add a new member, Account, then the footer links', () => {
    inOrder(settings, ['<ProfileSwitcher', '<SettingsProfile', '<AddMemberRow', '<AccountCard />', '<GuestFooter />']);
  });

  it('the member section is: header, shares, Edit details, quiet Deactivate / Reactivate', () => {
    const loaded = settingsProfile.slice(settingsProfile.indexOf('return (\n    <>\n      {notice'));
    inOrder(loaded, ['<MemberHeader', '<ShareCard', '<EditDetailsRow', '<LifecycleCard']);
  });

  it('the loading placeholder has the same parts in the same order', () => {
    const skeleton = settingsProfile.slice(settingsProfile.indexOf('function SettingsSkeleton'), settingsProfile.indexOf('function MemberHeader'));
    inOrder(skeleton, ['status-card', 'share-card', 'settings-rows', 'lifecycle-quiet']);
    expect(skeleton).toContain('copy.settings.editRow');
    expect(skeleton).toContain('copy.lifecycle.activeInfo');
    expect(skeleton).toContain('copy.lifecycle.deactivateButton');
  });

  it('Account holds Change password and Log out', () => {
    expect(accountCard).toContain('to="/change-password"');
    expect(accountCard).toContain('<LogoutButton />');
    expect(copy.settings.accountTitle).toBe('Account');
  });

  it('Add a new member shows the count and keeps the limit row', () => {
    expect(profileLinks).toContain('profileCountText(profileCount)');
    expect(profileLinks).toContain('profileLimitText()');
    expect(profileLinks).toContain('/settings/add-member?p=');
    expect(profileLinks).toContain('/settings/profile?p=');
  });

  it('Deactivate and Reactivate are quiet links, with the same confirm step and the same API calls', () => {
    expect(lifecycleCard).toContain('lifecycle-quiet__action');
    expect(lifecycleCard).not.toContain('btn btn--danger btn--block');
    expect(lifecycleCard).toContain('deactivateProfile(status.profile_id)');
    expect(lifecycleCard).toContain('reactivateProfile(status.profile_id)');
    expect(lifecycleCard).toContain('confirmText(status, confirmKind)');
  });
});
