import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import indexHtml from '../../../index.html?raw';
import headers from '../../../public/_headers?raw';
import captchaBox from './CaptchaBox.tsx?raw';
import hook from './useTurnstile.ts?raw';
import loginPage from './LoginPage.tsx?raw';
import signupPage from './SignupPage.tsx?raw';

// No DOM test setup in this project: the wiring is guarded by reading the source. The state machine itself is in
// captchaStatus.test.ts.
describe('useTurnstile draws the widget whenever its container exists', () => {
  it('stores the container in state through a CALLBACK ref and re-runs the render effect when it changes', () => {
    expect(hook).toContain('const [container, setContainer] = useState<HTMLDivElement | null>(null);');
    expect(hook).toContain('containerRef: setContainer');
    expect(hook).toContain('}, [siteKey, container, state.attempt, dispatch]);');
    // the old behaviour: a plain ref read once, silently skipping a container that is not there yet
    expect(hook).not.toContain('useRef<HTMLDivElement');
    expect(hook).not.toContain('containerRef.current');
  });

  it('draws one widget at a time: the effect removes its widget before the next one is drawn', () => {
    expect(hook).toContain('window.turnstile.remove(id)');
    expect(hook).toContain("dispatch({ type: 'containerGone' })");
    expect(hook.match(/window\.turnstile\.render\(/g)?.length).toBe(1);
  });

  it('starts the slow clock only after a render has begun, and the notice is soft (nothing is removed by it)', () => {
    expect(hook).toContain("dispatch({ type: 'renderStarted' })");
    expect(hook).toContain("dispatch({ type: 'slowTimer' })");
    expect(hook).not.toMatch(/childElementCount/);
    // the timer callback only dispatches: no remove, reset or retry in it
    const timer = hook.slice(hook.indexOf('const clockRunning'), hook.indexOf('// Draw the widget'));
    expect(timer).not.toMatch(/remove|reset|retry|render\(/);
  });

  it('asks Turnstile to refresh an expired token and a timed-out challenge by itself, and handles the timeout callback', () => {
    expect(hook).toContain("'refresh-expired': 'auto'");
    expect(hook).toContain("'refresh-timeout': 'auto'");
    expect(hook).toContain("'timeout-callback'");
    expect(hook).toContain("'expired-callback'");
  });

  it('does the one silent reset through the state machine, and logs only the error code', () => {
    expect(hook).toContain("dispatch({ type: 'error' }) === 'reset-widget'");
    expect(hook).toContain("console.warn('[turnstile] error code', safeErrorCode(code))");
    // nothing else is ever logged: no token, no key
    const logs = hook.match(/console\.\w+\([^)]*\)/g) ?? [];
    expect(logs.length).toBe(2);
    for (const line of logs) expect(line).not.toMatch(/token|value|siteKey|sitekey/i);
  });
});

describe('Login and Signup use the same box and the same slot', () => {
  it('both pages render the shared CaptchaBox from useTurnstile with the same site key', () => {
    for (const page of [loginPage, signupPage]) {
      expect(page).toContain('<CaptchaBox captcha={captcha} />');
      expect(page).toContain('useTurnstile(env.turnstileSiteKey)');
    }
  });

  it('the slot is one element with one class, in the shared box (its 65px minimum is in auth.css)', () => {
    expect(captchaBox).toContain('<div ref={captcha.containerRef} className="auth-captcha__slot" />');
    expect(loginPage).not.toContain('auth-captcha__slot');
    expect(signupPage).not.toContain('auth-captcha__slot');
  });

  it('shows the soft notice, the help line and the retry button for a slow check', () => {
    expect(captchaBox).toContain("view === 'slow'");
    expect(captchaBox).toContain('captcha.retry');
    expect(copy.auth.common.captchaSlow).toBe('The security check is taking longer than usual. Please wait a moment, or try again.');
    expect(copy.auth.common.captchaRetry).toBe('Try the security check again');
  });
});

describe('connecting to Cloudflare early', () => {
  it('index.html preconnects and dns-prefetches challenges.cloudflare.com', () => {
    expect(indexHtml).toContain('<link rel="preconnect" href="https://challenges.cloudflare.com" crossorigin />');
    expect(indexHtml).toContain('<link rel="dns-prefetch" href="https://challenges.cloudflare.com" />');
  });

  it('the Report-Only CSP still allows that host for scripts, frames and connections, so nothing breaks', () => {
    const csp = headers.split('\n').find((line) => line.includes('Content-Security-Policy-Report-Only')) ?? '';
    expect(csp).toMatch(/script-src[^;]*https:\/\/challenges\.cloudflare\.com/);
    expect(csp).toMatch(/frame-src[^;]*https:\/\/challenges\.cloudflare\.com/);
    expect(csp).toMatch(/connect-src[^;]*https:\/\/challenges\.cloudflare\.com/);
  });
});
