import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import logoutButton from '../auth/LogoutButton.tsx?raw';
import accountCard from './AccountCard.tsx?raw';
import lifecycleCard from './LifecycleCard.tsx?raw';
import memberSelect from './MemberSelect.tsx?raw';
import profileLinks from './ProfileLinks.tsx?raw';
import settingsRaw from './Settings.tsx?raw';
import settingsProfile from './SettingsProfile.tsx?raw';
import shareCard from './ShareCard.tsx?raw';
import { memberOptionLabel } from './profiles';

// No DOM test setup in this project: the layout is guarded by reading the source (and by pure helpers).
// A Windows checkout may have CRLF line endings; the markers below are written with plain new lines.
const settings = settingsRaw.replace(/\r\n/g, '\n');

function inOrder(source: string, markers: string[]) {
  const positions = markers.map((marker) => source.indexOf(marker));
  for (const position of positions) expect(position).toBeGreaterThan(-1);
  expect([...positions].sort((a, b) => a - b)).toEqual(positions);
}

describe('Settings is a grouped list (top to bottom)', () => {
  it('Back and the title, MEMBER (selector, then the member card), MORE, ACCOUNT, then the footer links', () => {
    inOrder(settings, [
      'copy.settings.back',
      'copy.settings.title',
      'copy.settings.sectionMember',
      '<MemberSelect',
      '<SettingsProfile',
      'copy.settings.sectionMore',
      '<AddMemberRow',
      '<InstructionsRow />',
      'copy.settings.accountTitle',
      '<AccountRows />',
      '<GuestFooter />',
    ]);
  });

  it('every section has a label, and the labels are the three short words', () => {
    expect(settings.match(/<SettingsSection label=/g)?.length).toBe(3);
    expect([copy.settings.sectionMember, copy.settings.sectionMore, copy.settings.accountTitle]).toEqual(['Member', 'More', 'Account']);
  });

  it('the selector row is drawn only for more than one member, and is not the dashboard chooser', () => {
    expect(settings).toContain('profiles.length > 1 && (');
    expect(settings).not.toContain('ProfileSwitcher');
    expect(memberSelect).toContain('role="radiogroup"');
    expect(memberSelect).toContain('memberOptionLabel(profile)');
  });

  it('the member card is ONE group: name and shares, Edit details, then the Deactivate / Reactivate row', () => {
    const loaded = settingsProfile.slice(settingsProfile.indexOf('<SettingsGroup id={SHARES_ANCHOR}>'));
    inOrder(loaded, ['<MemberHead', '<ShareCard', '<EditDetailsRow', '<LifecycleCard']);
    expect(settingsProfile.match(/<SettingsGroup/g)?.length).toBe(3); // skeleton, error, loaded: always one card
  });

  it('the loading placeholder has the same parts in the same order, drawn from the member list', () => {
    const skeleton = settingsProfile.slice(settingsProfile.indexOf('function SettingsSkeleton'), settingsProfile.indexOf('interface SettingsProfileProps'));
    inOrder(skeleton, ['<MemberHead profile={profile} />', 'share-block', 'copy.settings.editRow', 'settings-lifecycle']);
    expect(skeleton).toContain('copy.lifecycle.reactivateButton');
    expect(skeleton).toContain('copy.lifecycle.deactivateButton');
    expect(skeleton).toContain('copy.lifecycle.cancelScheduled');
  });

  it('Account holds Change password as a row, and Log out is a red button under the card, not a row of it', () => {
    expect(accountCard).toContain('to="/change-password"');
    expect(accountCard).not.toContain('LogoutButton');
    inOrder(settings, ['<AccountRows />', '</SettingsGroup>\n            <LogoutButton danger />', '</SettingsSection>\n        )}\n      </main>']);
    expect(logoutButton).toContain("danger ? 'btn btn--danger settings-logout' : 'btn btn--secondary'");
    expect(logoutButton).not.toContain('settings-row');
  });

  it('More holds Add a new member with the count and keeps the limit row', () => {
    expect(profileLinks).toContain('profileCountText(profileCount)');
    expect(profileLinks).toContain('profileLimitText()');
    expect(profileLinks).toContain('/settings/add-member?p=');
    expect(profileLinks).toContain('/settings/profile?p=');
  });

  it('Deactivate is the last row, red, with the same confirm step and the same API calls', () => {
    expect(lifecycleCard).toContain('settings-row--danger');
    expect(lifecycleCard).toContain('deactivateProfile(status.profile_id)');
    expect(lifecycleCard).toContain('reactivateProfile(status.profile_id)');
    expect(lifecycleCard).toContain('confirmText(status, confirmKind)');
    // no subtitle for a plain active member (nothing to explain)
    expect(lifecycleCard).toContain(': null;');
  });

  it('the share block keeps its rules and has no reserved empty lines', () => {
    expect(shareCard).toContain('requestShareChange(status.profile_id, shares)');
    expect(shareCard).toContain('status.next_shares !== null && value !== status.next_shares && (');
    expect(shareCard).not.toContain('<Card');
  });
});

describe('memberOptionLabel (the text of a selector row)', () => {
  it('is "Name · C/o X", with the care-of part only when there is one', () => {
    expect(memberOptionLabel({ full_name: 'Amina Khan', care_of: 'Hameed', is_active: true })).toBe('Amina Khan · C/o Hameed');
    expect(memberOptionLabel({ full_name: 'Amina Khan', care_of: null, is_active: true })).toBe('Amina Khan');
  });

  it('marks a deactivated member in the text', () => {
    expect(memberOptionLabel({ full_name: 'Zaid', care_of: 'Amina', is_active: false })).toBe('Zaid (Deactivated) · C/o Amina');
    expect(memberOptionLabel({ full_name: 'Zaid', care_of: null, is_active: false })).toBe('Zaid (Deactivated)');
  });
});
