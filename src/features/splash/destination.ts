// Where the splash goes (decisions item 51). Pure, so every case is tested without a browser.
import type { AuthStatus } from '../auth/AuthContext';
import { homePathFor } from '../auth/homePath';

export const SPLASH_MS = 1500; // shortest time on screen (none with reduced motion)
export const SPLASH_MAX_WAIT_MS = 5000; // from opening: after this the splash stops waiting for the login

export interface SplashState {
  status: AuthStatus;
  isAdmin: boolean | null; // null while the admin check runs
  mustChange: boolean; // the password was reset by the admin
  online: boolean; // navigator.onLine: false only when the phone knows it has no connection
  minimumDone: boolean;
  timedOut: boolean;
}

// A path to open, or null to stay on the splash. The guest home is public, so it is the safe answer whenever the
// login cannot be known: offline, or still unknown at the cap.
export function splashDestination({ status, isAdmin, mustChange, online, minimumDone, timedOut }: SplashState): string | null {
  if (!minimumDone) return null;
  if (!online || status === 'signedOut') return '/home';
  if (status === 'signedIn') {
    if (mustChange) return '/change-password'; // admin or donor alike, so no need to wait for the role
    if (isAdmin !== null) return homePathFor({ status, isAdmin });
  }
  return timedOut ? '/home' : null;
}
