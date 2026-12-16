import { describe, expect, it } from 'vitest';
import guestHeader from '../guest/GuestHeader.tsx?raw';
import { guideContent } from '../../content/instructions';
import { SPLASH_MAX_WAIT_MS, SPLASH_MS, splashDestination, type SplashState } from './destination';
import splash from './Splash.tsx?raw';

// a signed-in donor, after the shortest time on screen
const donor: SplashState = { status: 'signedIn', isAdmin: false, mustChange: false, online: true, minimumDone: true, timedOut: false };
const go = (change: Partial<SplashState>) => splashDestination({ ...donor, ...change });

describe('where the splash goes', () => {
  it('stays 1.5 s even when the answer is already known, and never waits more than 5 s', () => {
    expect(SPLASH_MS).toBe(1500);
    expect(SPLASH_MAX_WAIT_MS).toBe(5000);
    expect(go({ minimumDone: false })).toBeNull();
    expect(go({ minimumDone: false, status: 'signedOut', isAdmin: false })).toBeNull();
    expect(go({ minimumDone: false, online: false })).toBeNull();
  });

  it('sends each visitor to their own home', () => {
    expect(go({ status: 'signedOut', isAdmin: false })).toBe('/home');
    expect(go({})).toBe('/dashboard');
    expect(go({ isAdmin: true })).toBe('/admin');
  });

  it('sends a forced password change to that page, without waiting for the role', () => {
    for (const isAdmin of [false, true, null]) expect(go({ mustChange: true, isAdmin })).toBe('/change-password');
  });

  it('waits while the login or the role is unknown, then gives up to the guest home', () => {
    for (const unknown of [{ status: 'loading', isAdmin: null }, { isAdmin: null }] as const) {
      expect(go(unknown)).toBeNull();
      expect(go({ ...unknown, timedOut: true })).toBe('/home');
    }
  });

  it('keeps a known answer at the cap', () => {
    expect(go({ timedOut: true })).toBe('/dashboard');
    expect(go({ timedOut: true, isAdmin: true })).toBe('/admin');
  });

  it('goes to the guest home when the phone is offline, whatever the login says', () => {
    for (const change of [{}, { isAdmin: true }, { mustChange: true }, { status: 'loading', isAdmin: null }, { isAdmin: null }] as const) {
      expect(go({ ...change, online: false })).toBe('/home');
    }
  });
});

describe('the splash screen', () => {
  it('asks the rule above and replaces itself, so "back" does not return to it', () => {
    expect(splash).toContain('const to = splashDestination({');
    expect(splash).toContain('mustChange: mustChangePassword(auth.user),');
    expect(splash).toContain('online: navigator.onLine,');
    expect(splash).toContain('if (to) void navigate(to, { replace: true });');
    expect(splash).not.toMatch(/navigate\(['"]/);
  });

  it('sets both timers once, clears both, and has no shortest time with reduced motion', () => {
    expect(splash).toContain("window.matchMedia('(prefers-reduced-motion: reduce)').matches");
    expect(splash).toContain('window.setTimeout(() => setMinimumDone(true), SPLASH_MS)');
    expect(splash).toContain('window.setTimeout(() => setTimedOut(true), SPLASH_MAX_WAIT_MS)');
    expect(splash.match(/window\.clearTimeout\(/g)?.length).toBe(2);
    expect(splash).toMatch(/window\.clearTimeout\(cap\);\s*\};\s*\}, \[\]\);/);
  });
});

describe('the guide says the same', () => {
  it('step B1 starts with opening the app, which goes to the dashboard when logged in', () => {
    expect(guideContent.en.donors.monthly.steps.login.startsWith('Open the app. If you are logged in, your dashboard opens.')).toBe(true);
    expect(guideContent.ml.donors.monthly.steps.login.startsWith('ആപ്പ് തുറക്കുക. ')).toBe(true);
  });
});

describe('guest Home for a signed-in visitor', () => {
  it('hides "Log In / Register" and routes signed-in visitors via the nav bar instead of a "My dashboard" pill', () => {
    expect(guestHeader).toContain('const home = useHomePath();');
    expect(guestHeader).toContain("const own = home !== '/home';");
    expect(guestHeader).toContain('{!own && (');
    expect(guestHeader).toContain("to=\"/login\"");
    expect(guestHeader).toContain('{copy.header.loginRegister}');
    expect(guestHeader).not.toContain('copy.header.myDashboard');
  });
});
