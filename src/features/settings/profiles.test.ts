import { describe, expect, it } from 'vitest';
import { MAX_PROFILES, canAddProfile, profileCountText, profileLimitText } from './profiles';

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
