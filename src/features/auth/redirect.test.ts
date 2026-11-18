import { describe, expect, it } from 'vitest';
import { postLoginTarget } from './redirect';

describe('postLoginTarget', () => {
  it('sends admins to /admin whatever the origin', () => {
    expect(postLoginTarget({ isAdmin: true })).toBe('/admin');
    expect(postLoginTarget({ isAdmin: true, from: '/settings' })).toBe('/admin');
  });

  it('returns non-admins to the page they were sent away from', () => {
    expect(postLoginTarget({ isAdmin: false, from: '/settings' })).toBe('/settings');
    expect(postLoginTarget({ isAdmin: false, from: '/settings?tab=1' })).toBe('/settings?tab=1');
  });

  it('defaults to /dashboard', () => {
    expect(postLoginTarget({ isAdmin: false })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: undefined })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: 42 })).toBe('/dashboard');
  });

  it('never returns a non-admin to /admin', () => {
    expect(postLoginTarget({ isAdmin: false, from: '/admin' })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: '/admin/users' })).toBe('/dashboard');
  });

  it('never returns to an auth page', () => {
    expect(postLoginTarget({ isAdmin: false, from: '/login' })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: '/signup' })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: '/forgot-password' })).toBe('/dashboard');
  });

  it('sends an account that must change its password to /change-password first', () => {
    expect(postLoginTarget({ isAdmin: false, mustChange: true })).toBe('/change-password');
    expect(postLoginTarget({ isAdmin: true, mustChange: true })).toBe('/change-password');
    expect(postLoginTarget({ isAdmin: false, from: '/settings', mustChange: true })).toBe('/change-password');
  });

  it('ignores values that are not in-app paths', () => {
    expect(postLoginTarget({ isAdmin: false, from: '//evil.example' })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: 'https://evil.example' })).toBe('/dashboard');
    expect(postLoginTarget({ isAdmin: false, from: 'settings' })).toBe('/dashboard');
  });
});
