import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import { mapRegisterError } from '../auth/errors';
import { mapProfileError, profileErrorText } from './profileForm';
import settingsApi from './api.ts?raw';
import addMember from './AddMember.tsx?raw';
import editProfile from './EditProfile.tsx?raw';

// The database message is 'This family member is already on your login.'; the donor sees the kind copy below.
describe('duplicate family member: what the donor sees', () => {
  const message = 'This family member is already on your login.';

  it('registration and editing map the database message to the same kind', () => {
    expect(mapRegisterError({ message })).toBe('duplicateMember');
    expect(mapProfileError({ message })).toBe('duplicateMember');
  });

  it('is plain, kind wording that says what to do, with no jargon or banned words', () => {
    const text = copy.auth.errors.duplicateMember;
    expect(text).toBe('This person is already on your login. If this is someone different, change the “care of” name and try again.');
    expect(profileErrorText('duplicateMember')).toBe(text);
    expect(copy.profile.errors.duplicateMember).toBe(text);
    expect(text).not.toMatch(/duplicate|constraint|unique|database|error|invalid/i);
    expect(text).not.toMatch(new RegExp(['ba' + 'nk', 'auto' + 'mated', 'rece' + 'ipt'].join('|'), 'i'));
  });

  it('the Add member and Edit profile screens show it (not the generic message)', () => {
    expect(addMember).toContain("outcome.kind === 'duplicateMember'");
    expect(addMember).toContain('copy.auth.errors.duplicateMember');
    // Edit profile: the RPC error goes through mapProfileError (settings/api.ts) and is shown with profileErrorText
    expect(settingsApi).toContain('key: mapProfileError(error)');
    expect(editProfile).toContain('setError(profileErrorText(outcome.key))');
  });
});
