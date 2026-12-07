// The "Install app" card (decisions item 48): which version to show, and how long a dismissal lasts. Pure.

// quick = the compact card on Home and Log in, which can be closed. full = the card on About and Settings.
export type InstallPlacement = 'quick' | 'full';

export type InstallVariant =
  | 'hidden'
  | 'prompt' // the browser offered installing: show the Install button
  | 'ios' // iPhone or iPad: the Share menu
  | 'menu' // a Chromium browser that has not offered it: the browser menu
  | 'openInBrowser'; // this view cannot install

export interface InstallFacts {
  userAgent: string;
  maxTouchPoints: number;
  standalone: boolean; // opened as the installed app
  installed: boolean; // installed during this visit
  canPrompt: boolean;
  placement: InstallPlacement;
}

// Views inside other apps. Android WebView marks itself with "; wv)".
const IN_APP = /FBAN|FBAV|FB_IAB|Instagram|Line\/|MicroMessenger|Snapchat|LinkedInApp|Twitter|; wv\)/i;

export function installVariant(facts: InstallFacts): InstallVariant {
  const { userAgent: ua, placement } = facts;
  if (facts.standalone || facts.installed) return 'hidden';
  if (facts.canPrompt) return 'prompt';

  // an iPad in "desktop mode" calls itself a Mac, but has a touch screen
  const ios = /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && facts.maxTouchPoints > 1);
  // on iOS, a web view of another app has no "Safari/" in its name
  if (IN_APP.test(ua) || (ios && (/GSA\//.test(ua) || !/Safari\//.test(ua)))) return 'openInBrowser';
  if (ios) return 'ios';

  // Chrome offers no prompt when the app is already installed or not yet eligible: do not send the user elsewhere
  if (/Chrome\/|Chromium\//.test(ua)) return placement === 'full' ? 'menu' : 'hidden';

  if (/Android|Mobi/i.test(ua)) return 'openInBrowser';
  return placement === 'full' ? 'openInBrowser' : 'hidden';
}

export function isStandalone(view: { matchMedia?: (query: string) => { matches: boolean }; navigator: object }): boolean {
  // navigator.standalone is Safari's own, so it is not in the TypeScript types
  const iosStandalone = (view.navigator as { standalone?: boolean }).standalone === true;
  return iosStandalone || view.matchMedia?.('(display-mode: standalone)').matches === true;
}

export const DISMISS_KEY = 'install-card-dismissed-at';
export const DISMISS_MS = 14 * 24 * 60 * 60 * 1000;

// A missing, unreadable or future value counts as "not dismissed".
export function isDismissed(stored: string | null, now: number): boolean {
  const at = stored === null ? Number.NaN : Number(stored);
  const age = now - at;
  return at > 0 && age >= 0 && age < DISMISS_MS;
}

// localStorage can throw (private mode, blocked storage), also on just reaching it: hence the getter.
type StorageGetter = () => Pick<Storage, 'getItem' | 'setItem'>;

export function readDismissed(storage: StorageGetter, now: number): boolean {
  try {
    return isDismissed(storage().getItem(DISMISS_KEY), now);
  } catch {
    return false;
  }
}

export function writeDismissed(storage: StorageGetter, now: number): void {
  try {
    storage().setItem(DISMISS_KEY, String(now));
  } catch {
    // the card still stays closed for this visit (the caller remembers it)
  }
}
