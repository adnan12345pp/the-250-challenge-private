import type { AuthStatus } from './AuthContext';

// Where "home" is for whoever is looking at the page: a signed-in donor's dashboard, a signed-in admin's dashboard, a
// signed-out visitor's guest home. While the session is still loading, or the admin check is still running, the
// destination is the guest home: it is public (no guard, no redirect), so a wrong guess costs nothing and the link
// is corrected as soon as the answer arrives (no flash of a protected page, no bounce through /login).
export function homePathFor(auth: { status: AuthStatus; isAdmin: boolean | null }): string {
  if (auth.status !== 'signedIn') return '/home';
  if (auth.isAdmin === true) return '/admin';
  if (auth.isAdmin === false) return '/dashboard';
  return '/home';
}
