// What the security check (Turnstile) box should say. Pure, so it is unit tested.

// If the widget has not produced a token after this long and has not reported an error, it is probably blocked
// (an ad or content blocker, a network filter) and the visitor needs help and a retry.
export const CAPTCHA_SLOW_MS = 10000;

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
