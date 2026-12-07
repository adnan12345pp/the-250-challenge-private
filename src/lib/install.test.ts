import { describe, expect, it } from 'vitest';
import { DISMISS_KEY, DISMISS_MS, installVariant, isDismissed, isStandalone, readDismissed, writeDismissed, type InstallFacts } from './install';

// Sample browser names, shortened to the parts that matter.
const UA = {
  androidChrome: 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
  samsung: 'Mozilla/5.0 (Linux; Android 13; SM-A536E) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/24.0 Chrome/117.0 Mobile Safari/537.36',
  androidFirefox: 'Mozilla/5.0 (Android 14; Mobile; rv:127.0) Gecko/127.0 Firefox/127.0',
  androidWebView: 'Mozilla/5.0 (Linux; Android 13; Pixel 7; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/126.0 Mobile Safari/537.36',
  androidInstagram: 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36 Instagram 330.0',
  iphoneSafari: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1',
  iphoneChrome: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0 Mobile/15E148 Safari/604.1',
  iphoneFacebook: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 [FBAN/FBIOS;FBAV/470.0]',
  iphoneWebView: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
  iphoneGoogleApp: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) GSA/320.0 Mobile/15E148 Safari/604.1',
  macOrIpad: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15',
  desktopChrome: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36',
  desktopFirefox: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:127.0) Gecko/20100101 Firefox/127.0',
};

function variants(userAgent: string, extra: Partial<InstallFacts> = {}) {
  const facts = { userAgent, maxTouchPoints: 5, standalone: false, installed: false, canPrompt: false, ...extra };
  return [installVariant({ ...facts, placement: 'quick' }), installVariant({ ...facts, placement: 'full' })];
}

describe('installVariant [Home and Log in, About and Settings]', () => {
  it('shows nothing anywhere once installed or opened as the app', () => {
    for (const ua of Object.values(UA)) {
      expect(variants(ua, { standalone: true, canPrompt: true })).toEqual(['hidden', 'hidden']);
      expect(variants(ua, { installed: true })).toEqual(['hidden', 'hidden']);
    }
  });

  it('offers the button whenever the browser offered installing', () => {
    expect(variants(UA.androidChrome, { canPrompt: true })).toEqual(['prompt', 'prompt']);
    expect(variants(UA.desktopChrome, { canPrompt: true, maxTouchPoints: 0 })).toEqual(['prompt', 'prompt']);
  });

  it('explains the Share menu on iPhone and iPad', () => {
    expect(variants(UA.iphoneSafari)).toEqual(['ios', 'ios']);
    expect(variants(UA.iphoneChrome)).toEqual(['ios', 'ios']);
    expect(variants(UA.macOrIpad, { maxTouchPoints: 5 })).toEqual(['ios', 'ios']);
  });

  it('sends views inside other apps to a real browser', () => {
    for (const ua of [UA.androidWebView, UA.androidInstagram, UA.iphoneFacebook, UA.iphoneWebView, UA.iphoneGoogleApp]) {
      expect(variants(ua), ua).toEqual(['openInBrowser', 'openInBrowser']);
    }
  });

  it('does not send a Chromium browser elsewhere when it has not offered yet', () => {
    for (const ua of [UA.androidChrome, UA.samsung, UA.desktopChrome]) expect(variants(ua), ua).toEqual(['hidden', 'menu']);
  });

  it('hints on other phones, and on other computers only on About and Settings', () => {
    expect(variants(UA.androidFirefox)).toEqual(['openInBrowser', 'openInBrowser']);
    expect(variants(UA.desktopFirefox, { maxTouchPoints: 0 })).toEqual(['hidden', 'openInBrowser']);
    expect(variants(UA.macOrIpad, { maxTouchPoints: 0 })).toEqual(['hidden', 'openInBrowser']);
  });
});

describe('isStandalone', () => {
  const view = (standalone: boolean | undefined, matches: boolean) => ({
    navigator: { standalone },
    matchMedia: (query: string) => ({ matches: matches && query === '(display-mode: standalone)' }),
  });

  it('is true for the display mode or the iOS flag', () => {
    expect(isStandalone(view(undefined, true))).toBe(true);
    expect(isStandalone(view(true, false))).toBe(true);
    expect(isStandalone(view(false, false))).toBe(false);
    expect(isStandalone({ navigator: {} })).toBe(false);
  });
});

describe('closing the card', () => {
  const now = 1_800_000_000_000;

  it('lasts 14 days', () => {
    expect(DISMISS_MS).toBe(14 * 86_400_000);
    expect(isDismissed(String(now), now)).toBe(true);
    expect(isDismissed(String(now - DISMISS_MS + 3_600_000), now)).toBe(true); // 13 days 23 hours
    expect(isDismissed(String(now - DISMISS_MS), now)).toBe(false);
  });

  it('ignores a missing, unreadable or future value', () => {
    for (const stored of [null, '', 'yes', 'NaN', '-5', '0', String(now + 60_000)]) {
      expect(isDismissed(stored, now), String(stored)).toBe(false);
    }
  });

  it('writes the time and reads it back', () => {
    const data = new Map<string, string>();
    const storage = () => ({ getItem: (key: string) => data.get(key) ?? null, setItem: (key: string, value: string) => void data.set(key, value) });
    expect(readDismissed(storage, now)).toBe(false);
    writeDismissed(storage, now);
    expect(data.get(DISMISS_KEY)).toBe(String(now));
    expect(readDismissed(storage, now + 1000)).toBe(true);
  });

  it('survives storage that throws', () => {
    const blocked = () => {
      throw new Error('SecurityError');
    };
    expect(readDismissed(blocked, now)).toBe(false);
    expect(() => writeDismissed(blocked, now)).not.toThrow();
  });
});
