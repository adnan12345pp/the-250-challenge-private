import { describe, expect, it } from 'vitest';
import { mapProfileError, profileErrorText, profileFormChanged, validateProfileForm } from './profileForm';

describe('validateProfileForm (name 3 to 100, C/o up to 100, trimmed)', () => {
  it('accepts a normal name and an empty C/o, trimming both', () => {
    expect(validateProfileForm({ name: '  Amina Khan ', careOf: '   ' })).toEqual({ ok: true, name: 'Amina Khan', careOf: null });
    expect(validateProfileForm({ name: 'Amina', careOf: ' Mr Hameed ' })).toEqual({ ok: true, name: 'Amina', careOf: 'Mr Hameed' });
  });

  it('accepts exactly 100 characters and rejects 101, counting characters not bytes', () => {
    expect(validateProfileForm({ name: 'a'.repeat(100), careOf: 'c'.repeat(100) }).ok).toBe(true);
    expect(validateProfileForm({ name: 'é'.repeat(100), careOf: 'é'.repeat(100) }).ok).toBe(true);
    const longName = validateProfileForm({ name: 'a'.repeat(101), careOf: '' });
    expect(longName.ok).toBe(false);
    if (!longName.ok) expect(longName.nameError).toMatch(/at most 100/);
    const longCare = validateProfileForm({ name: 'Amina', careOf: 'c'.repeat(101) });
    expect(longCare.ok).toBe(false);
    if (!longCare.ok) expect(longCare.careOfError).toMatch(/at most 100/);
  });

  it('rejects a name under 3 characters, also with padding', () => {
    for (const name of ['', ' ', 'A', ' A ', 'Al', '  Al  ']) {
      const result = validateProfileForm({ name, careOf: '' });
      expect(result.ok).toBe(false);
      if (!result.ok) expect(result.nameError).toMatch(/at least 3/);
    }
  });

  it('saves a C/o change for a member whose saved name has 2 characters', () => {
    expect(validateProfileForm({ name: 'Al', careOf: 'Mr Hameed' }, 'Al')).toEqual({ ok: true, name: 'Al', careOf: 'Mr Hameed' });
    expect(validateProfileForm({ name: 'Jo', careOf: '' }, 'Al').ok).toBe(false);
  });

  it('reports both errors at once', () => {
    const result = validateProfileForm({ name: 'A', careOf: 'c'.repeat(101) });
    expect(result.ok).toBe(false);
    if (!result.ok) {
      expect(result.nameError).not.toBeNull();
      expect(result.careOfError).not.toBeNull();
    }
  });
});

describe('profileFormChanged', () => {
  const saved = { full_name: 'Amina Khan', care_of: 'Mr Hameed' };

  it('is false for the same values, with padding and a blank-vs-null C/o', () => {
    expect(profileFormChanged(saved, { name: 'Amina Khan', careOf: 'Mr Hameed' })).toBe(false);
    expect(profileFormChanged(saved, { name: '  Amina Khan ', careOf: ' Mr Hameed ' })).toBe(false);
    expect(profileFormChanged({ full_name: 'Amina', care_of: null }, { name: 'Amina', careOf: '   ' })).toBe(false);
  });

  it('is true when the name or the C/o differs', () => {
    expect(profileFormChanged(saved, { name: 'Amina K Khan', careOf: 'Mr Hameed' })).toBe(true);
    expect(profileFormChanged(saved, { name: 'Amina Khan', careOf: '' })).toBe(true);
    expect(profileFormChanged({ full_name: 'Amina', care_of: null }, { name: 'Amina', careOf: 'Father' })).toBe(true);
  });
});

describe('mapProfileError', () => {
  it('maps the RPC messages', () => {
    expect(mapProfileError({ message: 'Profile not found or unauthorized.' })).toBe('notFound');
    expect(mapProfileError({ message: 'This family member is already on your login.' })).toBe('duplicateMember');
    expect(mapProfileError({ message: 'Failed to fetch' })).toBe('network');
    expect(mapProfileError({ message: 'boom' })).toBe('generic');
    expect(mapProfileError(null)).toBe('generic');
  });

  it('has friendly text and no banned wording', () => {
    for (const key of ['notFound', 'duplicateMember', 'network', 'generic'] as const) {
      expect(profileErrorText(key).length).toBeGreaterThan(5);
      expect(profileErrorText(key)).not.toMatch(new RegExp('ban' + 'k', 'i'));
    }
  });
});
