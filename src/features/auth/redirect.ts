const AUTH_PATHS = ['/login', '/signup', '/forgot-password'];

// Where to go after a successful login. An account that must change its password goes to
// /change-password first. Admins then go to /admin; everyone else returns to the page they were sent
// away from (never an /admin or auth page), otherwise to /dashboard.
export function postLoginTarget({
  isAdmin,
  from,
  mustChange = false,
}: {
  isAdmin: boolean;
  from?: unknown;
  mustChange?: boolean;
}): string {
  if (mustChange) return '/change-password';
  if (isAdmin) return '/admin';
  if (
    typeof from === 'string' &&
    from.startsWith('/') &&
    !from.startsWith('//') &&
    !from.startsWith('/admin') &&
    !AUTH_PATHS.some((path) => from === path || from.startsWith(`${path}?`) || from.startsWith(`${path}/`))
  ) {
    return from;
  }
  return '/dashboard';
}
