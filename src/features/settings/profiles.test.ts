import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import { MAX_CARE_OF_LENGTH } from '../auth/validation';
import completeRegistration from '../auth/CompleteRegistration.tsx?raw';
import signupPage from '../auth/SignupPage.tsx?raw';
import addMember from './AddMember.tsx?raw';
import { MAX_PROFILES, canAddProfile, defaultCareOf, profileCountText, profileLimitText } from './profiles';

describe('defaultCareOf (C/o suggested for a new family member)', () => {
  const profile = (full_name: string, care_of: string | null = null) => ({ full_name, care_of });

  it('is the full name of the first (oldest) profile, and not that profile\'s own care of', () => {
    expect(defaultCareOf([profile('Muhammed Ali', 'Abdul Rahman'), profile('Fathima', 'Muhammed Ali')])).toBe('Muhammed Ali');
  });

  it('is empty when the login has no profile yet', () => {
    expect(defaultCareOf([])).toBe('');
  });

  it('uses the first profile even when it is deactivated or the list has many', () => {
    const many = Array.from({ length: 10 }, (_, i) => profile(`Person ${i}`));
    expect(defaultCareOf(many)).toBe('Person 0');
  });

  it('trims the name and handles an empty or blank first name', () => {
    expect(defaultCareOf([profile('  Muhammed  ')])).toBe('Muhammed');
    expect(defaultCareOf([profile('   ')])).toBe('');
  });

  it('is cut to the field limit by characters, not bytes (Malayalam and emoji stay whole)', () => {
    const long = 'അ'.repeat(MAX_CARE_OF_LENGTH + 20);
    const result = defaultCareOf([profile(long)]);
    expect([...result].length).toBe(MAX_CARE_OF_LENGTH);
    expect([...defaultCareOf([profile('😀'.repeat(150))])].length).toBe(MAX_CARE_OF_LENGTH);
  });
});

// No DOM test setup in this project: the screens are guarded by reading their source.
describe('C/o field wiring', () => {
  it('has the agreed placeholder text', () => {
    expect(copy.auth.signup.careOfPlaceholder).toBe('e.g., Muhammed (Father)');
  });

  it('signup (and the complete-registration form) start blank and show the placeholder', () => {
    for (const source of [signupPage, completeRegistration]) {
      expect(source).toContain("useState('')");
      expect(source).toContain('placeholder={copy.auth.signup.careOfPlaceholder}');
    }
    expect(signupPage).toMatch(/const \[careOf, setCareOf\] = useState\(''\)/);
  });

  it('add member suggests the holder name once, never over what the donor typed or cleared', () => {
    expect(addMember).toContain('defaultCareOf(profiles)');
    expect(addMember).toContain("state.status === 'ready' ? defaultCareOf(profiles) : ''");
    expect(addMember).toContain('careOfTouched.current = true');
    expect(addMember).toContain('if (!careOfTouched.current && suggestedCareOf');
    expect(addMember).toContain('placeholder={copy.auth.signup.careOfPlaceholder}');
    // it reads the list the screen already loads: no extra query
    expect(addMember).not.toMatch(/\.from\(|\.rpc\(/);
  });
});

describe('profile limit', () => {
  it('is 10 profiles per login, like the database', () => {
    expect(MAX_PROFILES).toBe(10);
  });

  it('allows adding up to the 10th profile and refuses the 11th', () => {
    expect(canAddProfile(0)).toBe(true);
    expect(canAddProfile(9)).toBe(true);
    expect(canAddProfile(10)).toBe(false);
    expect(canAddProfile(11)).toBe(false);
  });

  it('shows "N of 10 profiles" and the limit message', () => {
    expect(profileCountText(3)).toBe('3 of 10 profiles on this login');
    expect(profileLimitText()).toBe('You have reached the limit of 10 profiles on this login.');
  });
});
