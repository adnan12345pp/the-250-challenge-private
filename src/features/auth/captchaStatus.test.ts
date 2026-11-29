import { describe, expect, it } from 'vitest';
import {
  CAPTCHA_SLOW_MS,
  INITIAL_CAPTCHA_STATE,
  captchaReduce,
  captchaView,
  needsHelp,
  safeErrorCode,
  slowClockRunning,
  type CaptchaEvent,
  type CaptchaState,
} from './captchaStatus';

// Runs events through the reducer; returns the final state and every effect asked for.
function run(events: CaptchaEvent[], from: CaptchaState = INITIAL_CAPTCHA_STATE) {
  let state = from;
  const effects: string[] = [];
  for (const event of events) {
    const result = captchaReduce(state, event);
    state = result.state;
    effects.push(result.effect);
  }
  return { state, effects };
}

const started = run([{ type: 'renderStarted' }]).state;

describe('the slow notice (soft, 30 s)', () => {
  it('waits 30 seconds', () => {
    expect(CAPTCHA_SLOW_MS).toBe(30000);
  });

  it('never appears before a widget has started to render (the Signup container may come late)', () => {
    expect(run([{ type: 'slowTimer' }]).state.slow).toBe(false);
    expect(slowClockRunning(INITIAL_CAPTCHA_STATE)).toBe(false);
  });

  it('appears when a render has begun and there is still no token, and the clock stops running', () => {
    expect(slowClockRunning(started)).toBe(true);
    const { state } = run([{ type: 'slowTimer' }], started);
    expect(state.slow).toBe(true);
    expect(slowClockRunning(state)).toBe(false);
  });

  it('is only a notice: it does not fail the check, drop the render or touch the token budget', () => {
    const { state } = run([{ type: 'slowTimer' }], started);
    expect(state).toEqual({ ...started, slow: true });
    expect(state.failed).toBe(false);
    expect(state.started).toBe(true);
  });

  it('clears the moment a token arrives, and the check is ready at once', () => {
    const slow = run([{ type: 'slowTimer' }], started).state;
    const { state } = run([{ type: 'token', value: 'tok' }], slow);
    expect(state.slow).toBe(false);
    expect(state.token).toBe('tok');
    expect(captchaView({ enabled: true, ...state })).toBe('ready');
  });

  it('is ignored when there is already a token or the check failed', () => {
    const withToken = run([{ type: 'token', value: 'tok' }], started).state;
    expect(run([{ type: 'slowTimer' }], withToken).state.slow).toBe(false);
    const failed = run([{ type: 'scriptFailed' }], started).state;
    expect(run([{ type: 'slowTimer' }], failed).state.slow).toBe(false);
  });
});

describe('the one silent auto-reset', () => {
  it('first error or timeout: reset the widget quietly, nothing shown, token dropped', () => {
    for (const type of ['error', 'timeout'] as const) {
      const { state, effects } = run([{ type: 'token', value: 'tok' }, { type }], started);
      expect(effects[1]).toBe('reset-widget');
      expect(state.failed).toBe(false);
      expect(state.token).toBeNull();
      expect(state.autoResetUsed).toBe(true);
      expect(captchaView({ enabled: true, ...state })).toBe('waiting');
    }
  });

  it('second error: now it is a failure (message and retry), and no further reset', () => {
    const { state, effects } = run([{ type: 'error' }, { type: 'error' }], started);
    expect(effects).toEqual(['reset-widget', 'none']);
    expect(state.failed).toBe(true);
    expect(captchaView({ enabled: true, ...state })).toBe('failed');
    expect(needsHelp(captchaView({ enabled: true, ...state }))).toBe(true);
  });

  it('an error then a timeout counts as two', () => {
    expect(run([{ type: 'error' }, { type: 'timeout' }], started).state.failed).toBe(true);
  });

  it('a token gives the silent reset back, so a much later error is quiet again', () => {
    const { state, effects } = run([{ type: 'error' }, { type: 'token', value: 'tok' }, { type: 'error' }], started);
    expect(effects).toEqual(['reset-widget', 'none', 'reset-widget']);
    expect(state.failed).toBe(false);
  });

  it('a token after a hard failure clears it', () => {
    const failed = run([{ type: 'error' }, { type: 'error' }], started).state;
    expect(run([{ type: 'token', value: 'tok' }], failed).state.failed).toBe(false);
  });
});

describe('tokens, expiry, retry, container and script', () => {
  it('expiry drops the token (Turnstile refreshes it itself) without any notice', () => {
    const { state } = run([{ type: 'token', value: 'tok' }, { type: 'expired' }], started);
    expect(state.token).toBeNull();
    expect(state.failed).toBe(false);
    expect(state.slow).toBe(false);
  });

  it('using the token (after a submit) drops it but keeps the widget and the silent reset budget as they were', () => {
    const { state } = run([{ type: 'error' }, { type: 'token', value: 'tok' }, { type: 'tokenUsed' }], started);
    expect(state.token).toBeNull();
    expect(state.started).toBe(true);
    expect(state.autoResetUsed).toBe(false);
  });

  it('a script that cannot load is a hard failure', () => {
    const { state } = run([{ type: 'scriptFailed' }], started);
    expect(state.failed).toBe(true);
    expect(captchaView({ enabled: true, ...state })).toBe('failed');
  });

  it('retry starts over: no failure, no notice, a fresh silent reset, a new attempt number', () => {
    const failed = run([{ type: 'slowTimer' }, { type: 'error' }, { type: 'error' }], started).state;
    const { state } = run([{ type: 'retry' }], failed);
    expect(state).toEqual({ ...INITIAL_CAPTCHA_STATE, attempt: 1 });
    expect(run([{ type: 'retry' }, { type: 'retry' }], failed).state.attempt).toBe(2);
  });

  it('when the container leaves the page the widget is gone: token, notice and clock reset; a failure stays', () => {
    const slow = run([{ type: 'token', value: 'tok' }, { type: 'tokenUsed' }, { type: 'slowTimer' }], started).state;
    const gone = run([{ type: 'containerGone' }], slow).state;
    expect(gone).toMatchObject({ started: false, token: null, slow: false, failed: false });
    const failed = run([{ type: 'scriptFailed' }, { type: 'containerGone' }], started).state;
    expect(failed.failed).toBe(true);
  });
});

describe('the Signup scenarios', () => {
  it('container arrives late (stats loaded after the script): the clock starts only then, and a token ends it', () => {
    // nothing is drawn yet: no clock, no notice, however long the stats take
    expect(slowClockRunning(INITIAL_CAPTCHA_STATE)).toBe(false);
    const late = run([{ type: 'renderStarted' }]).state;
    expect(slowClockRunning(late)).toBe(true);
    const done = run([{ type: 'token', value: 'tok' }], late).state;
    expect(slowClockRunning(done)).toBe(false);
    expect(captchaView({ enabled: true, ...done })).toBe('ready');
  });

  it('stats reload: the form (and its container) leaves, then comes back: a widget is drawn again and a new token works', () => {
    const { state } = run(
      [
        { type: 'renderStarted' },
        { type: 'token', value: 'first' },
        { type: 'containerGone' }, // the form unmounted for the reload
        { type: 'renderStarted' }, // the form is back
        { type: 'token', value: 'second' },
      ],
      INITIAL_CAPTCHA_STATE,
    );
    expect(state.token).toBe('second');
    expect(state.started).toBe(true);
    expect(state.failed).toBe(false);
  });
});

describe('safeErrorCode (what may be logged)', () => {
  it('lets a short code through, as a string or a number', () => {
    expect(safeErrorCode('110200')).toBe('110200');
    expect(safeErrorCode(300030)).toBe('300030');
    expect(safeErrorCode('invalid-input_1')).toBe('invalid-input_1');
  });

  it('never lets a token, a key or an object through', () => {
    const tokenLike = '0.' + 'a'.repeat(300);
    expect(safeErrorCode(tokenLike)).toBe('unknown');
    expect(safeErrorCode('0x4AAAAAAA_sitekey_like_value')).toBe('unknown');
    expect(safeErrorCode({ token: 'x' })).toBe('unknown');
    expect(safeErrorCode('has space')).toBe('unknown');
    expect(safeErrorCode(undefined)).toBe('unknown');
    expect(safeErrorCode(null)).toBe('unknown');
    expect(safeErrorCode('')).toBe('unknown');
  });
});

describe('captchaView', () => {
  const base = { enabled: true, token: null, failed: false, slow: false };

  it('shows nothing when no site key is configured', () => {
    expect(captchaView({ ...base, enabled: false })).toBe('hidden');
    expect(captchaView({ ...base, enabled: false, failed: true })).toBe('hidden');
  });

  it('waits, then is ready with a token; a failure wins; slow only without a token', () => {
    expect(captchaView(base)).toBe('waiting');
    expect(captchaView({ ...base, token: 'abc' })).toBe('ready');
    expect(captchaView({ ...base, failed: true })).toBe('failed');
    expect(captchaView({ ...base, failed: true, token: 'abc' })).toBe('failed');
    expect(captchaView({ ...base, slow: true })).toBe('slow');
    expect(captchaView({ ...base, slow: true, token: 'abc' })).toBe('ready');
  });

  it('offers help and a retry for the two problems only', () => {
    expect(needsHelp('failed')).toBe(true);
    expect(needsHelp('slow')).toBe(true);
    expect(needsHelp('waiting')).toBe(false);
    expect(needsHelp('ready')).toBe(false);
    expect(needsHelp('hidden')).toBe(false);
  });
});
