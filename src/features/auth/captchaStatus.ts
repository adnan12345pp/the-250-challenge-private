// What the security check (Cloudflare Turnstile) box does and says. Pure (no DOM, no timers), so it is unit tested; the
// hook useTurnstile.ts feeds it events and acts on the effect it returns.

// The "taking longer than usual" notice appears this long after a widget started to render without a token. It is SOFT:
// it only adds a message and a retry button; the widget stays alive and keeps waiting, and the notice goes away the
// moment a token arrives.
export const CAPTCHA_SLOW_MS = 30000;

export interface CaptchaState {
  // the single-use token the form sends with the request
  token: string | null;
  // hard failure: the script could not load, or the widget failed again after its one silent reset
  failed: boolean;
  // soft notice: still no token after CAPTCHA_SLOW_MS (never set before a render has begun)
  slow: boolean;
  // a widget is being drawn into a container that exists (starts the slow clock)
  started: boolean;
  // the one silent auto-reset after an error or a timeout has been used (restored by a token or a manual retry)
  autoResetUsed: boolean;
  // bumped by a manual retry: the widget is removed and drawn again
  attempt: number;
}

export const INITIAL_CAPTCHA_STATE: CaptchaState = {
  token: null,
  failed: false,
  slow: false,
  started: false,
  autoResetUsed: false,
  attempt: 0,
};

export type CaptchaEvent =
  | { type: 'renderStarted' } // the container exists and the widget is being drawn
  | { type: 'containerGone' } // the container left the page (or the widget was removed): nothing is drawn any more
  | { type: 'scriptFailed' } // the Turnstile script could not be loaded
  | { type: 'token'; value: string }
  | { type: 'tokenUsed' } // the form sent the token: it is single use
  | { type: 'expired' } // the token expired; Turnstile refreshes it by itself (refresh-expired: auto)
  | { type: 'error' } // the widget reported an error
  | { type: 'timeout' } // an interactive challenge timed out
  | { type: 'slowTimer' } // CAPTCHA_SLOW_MS passed
  | { type: 'retry' }; // the visitor pressed "Try the security check again"

// 'reset-widget': ask Turnstile to reset the widget (the silent auto-reset). The state is already updated.
export type CaptchaEffect = 'none' | 'reset-widget';

export function captchaReduce(state: CaptchaState, event: CaptchaEvent): { state: CaptchaState; effect: CaptchaEffect } {
  switch (event.type) {
    case 'renderStarted':
      return { state: { ...state, started: true }, effect: 'none' };

    case 'containerGone':
      // the widget is gone with its container: no token, no running clock, no notice; a failure stays a failure
      return { state: { ...state, started: false, token: null, slow: false }, effect: 'none' };

    case 'scriptFailed':
      return { state: { ...state, token: null, failed: true, slow: false }, effect: 'none' };

    case 'token':
      // a token ends every notice and gives back the silent reset
      return { state: { ...state, token: event.value, failed: false, slow: false, autoResetUsed: false }, effect: 'none' };

    case 'tokenUsed':
      return { state: { ...state, token: null }, effect: 'none' };

    case 'expired':
      return { state: { ...state, token: null }, effect: 'none' };

    case 'error':
    case 'timeout':
      // first one: reset quietly and let the widget try again; second one: tell the visitor
      if (!state.autoResetUsed) {
        return { state: { ...state, token: null, autoResetUsed: true }, effect: 'reset-widget' };
      }
      return { state: { ...state, token: null, failed: true, slow: false }, effect: 'none' };

    case 'slowTimer':
      // only while a render has begun and nothing has come of it
      if (!state.started || state.token !== null || state.failed) return { state, effect: 'none' };
      return { state: { ...state, slow: true }, effect: 'none' };

    case 'retry':
      return { state: { ...INITIAL_CAPTCHA_STATE, attempt: state.attempt + 1 }, effect: 'none' };
  }
}

// True while the slow clock should be running.
export function slowClockRunning(state: CaptchaState): boolean {
  return state.started && state.token === null && !state.failed && !state.slow;
}

// The error argument of Turnstile's error-callback is a short code such as "110200". Only a short code made of letters,
// digits, dash and underscore is ever logged; anything else (a token, a key, an object) becomes "unknown".
export function safeErrorCode(code: unknown): string {
  const text = typeof code === 'number' ? String(code) : typeof code === 'string' ? code : '';
  return /^[0-9A-Za-z_-]{1,16}$/.test(text) ? text : 'unknown';
}

export type CaptchaView = 'hidden' | 'waiting' | 'ready' | 'failed' | 'slow';

export function captchaView(state: { enabled: boolean; token: string | null; failed: boolean; slow: boolean }): CaptchaView {
  if (!state.enabled) return 'hidden';
  if (state.failed) return 'failed';
  if (state.token) return 'ready';
  return state.slow ? 'slow' : 'waiting';
}

// The help line and the retry button are shown for both problems.
export function needsHelp(view: CaptchaView): boolean {
  return view === 'failed' || view === 'slow';
}
