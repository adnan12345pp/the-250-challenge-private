import { describe, expect, it } from 'vitest';
import { homePathFor } from './homePath';

describe('homePathFor', () => {
  it('sends a signed-out visitor to the guest home', () => {
    expect(homePathFor({ status: 'signedOut', isAdmin: false })).toBe('/home');
  });
  it('sends a signed-in donor to the donor dashboard', () => {
    expect(homePathFor({ status: 'signedIn', isAdmin: false })).toBe('/dashboard');
  });
  it('sends a signed-in admin to the admin dashboard', () => {
    expect(homePathFor({ status: 'signedIn', isAdmin: true })).toBe('/admin');
  });
  it('uses the public guest home while auth is loading or the admin check is running (never a protected page)', () => {
    expect(homePathFor({ status: 'loading', isAdmin: null })).toBe('/home');
    expect(homePathFor({ status: 'signedIn', isAdmin: null })).toBe('/home');
  });
});
