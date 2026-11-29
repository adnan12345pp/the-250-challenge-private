// Share the payment QR as an IMAGE FILE through the phone's share sheet (Web Share API, level 2).
// Files only: the payload has the key `files` and nothing else (no text, url or title), so the receiving app gets the
// picture and nothing that could be turned into a link. Nothing here ever builds a upi:// link or a "Pay now" action.

export interface ShareCapableNavigator {
  canShare?: (data?: ShareData) => boolean;
  share?: (data?: ShareData) => Promise<void>;
}

// Support does not depend on the picture itself, so a tiny empty PNG file is enough to ask "can this browser share
// image files?". Never throws.
export function isFileShareSupported(nav: ShareCapableNavigator | undefined | null): boolean {
  if (!nav || typeof nav.share !== 'function' || typeof nav.canShare !== 'function') return false;
  try {
    return nav.canShare({ files: [new File([], 'qr.png', { type: 'image/png' })] }) === true;
  } catch {
    return false;
  }
}

// Phones and tablets: the primary pointer is a finger. Desktop browsers that can also share files (Chrome and Edge on
// Windows) are deliberately left out: they get the Save QR image button only.
export function isTouchDevice(matchMedia: ((query: string) => { matches: boolean }) | undefined | null): boolean {
  if (typeof matchMedia !== 'function') return false;
  try {
    return matchMedia('(pointer: coarse)').matches === true;
  } catch {
    return false;
  }
}

export function canShareQrFiles(
  nav: ShareCapableNavigator | undefined | null,
  matchMedia: ((query: string) => { matches: boolean }) | undefined | null,
): boolean {
  return isTouchDevice(matchMedia) && isFileShareSupported(nav);
}

// Reads the real browser (navigator, matchMedia). Synchronous, so the payment panel and its loading placeholder agree
// on the first render and nothing moves when the real panel replaces the placeholder. False outside a browser.
export function qrShareAvailable(): boolean {
  if (typeof navigator === 'undefined' || typeof window === 'undefined') return false;
  return canShareQrFiles(navigator, window.matchMedia?.bind(window));
}

// Exactly { files: [file] }.
export function qrSharePayload(file: File): { files: File[] } {
  return { files: [file] };
}

export type ShareOutcome = 'shared' | 'cancelled' | 'failed';

function isAbort(error: unknown): boolean {
  return typeof error === 'object' && error !== null && (error as { name?: unknown }).name === 'AbortError';
}

// navigator.share needs a fresh tap, so it is called straight away, before anything asynchronous (the File is built
// beforehand). Closing the share sheet is not an error: AbortError becomes 'cancelled' and is not shown to the donor.
export function shareQrFile(nav: ShareCapableNavigator, file: File): Promise<ShareOutcome> {
  let pending: Promise<void>;
  try {
    if (typeof nav.share !== 'function') return Promise.resolve('failed');
    pending = nav.share(qrSharePayload(file));
  } catch (error) {
    return Promise.resolve(isAbort(error) ? 'cancelled' : 'failed');
  }
  return pending.then(
    (): ShareOutcome => 'shared',
    (error: unknown): ShareOutcome => (isAbort(error) ? 'cancelled' : 'failed'),
  );
}
