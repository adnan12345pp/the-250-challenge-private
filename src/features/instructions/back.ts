import { copy } from '../../content/copy';

// Where the back button of /instructions goes: to Settings when the page was opened from there (the Settings row says
// so in the router state), otherwise home.
export function instructionsBack(state: unknown, home: string): { to: string; label: string } {
  const fromSettings = typeof state === 'object' && state !== null && (state as { from?: unknown }).from === 'settings';
  return fromSettings ? { to: '/settings', label: copy.profile.back } : { to: home, label: copy.pages.backHome };
}
