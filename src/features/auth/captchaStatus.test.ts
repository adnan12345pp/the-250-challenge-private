import { describe, expect, it } from 'vitest';
import { CAPTCHA_SLOW_MS, captchaView, needsHelp } from './captchaStatus';

const base = { enabled: true, token: null, failed: false, slow: false };

describe('captchaView', () => {
  it('shows nothing when no site key is configured', () => {
    expect(captchaView({ ...base, enabled: false })).toBe('hidden');
    expect(captchaView({ ...base, enabled: false, failed: true })).toBe('hidden');
  });

  it('waits while the widget loads, then is ready with a token', () => {
    expect(captchaView(base)).toBe('waiting');
    expect(captchaView({ ...base, token: 'abc' })).toBe('ready');
  });

  it('reports a failure (script blocked or widget error) before anything else', () => {
    expect(captchaView({ ...base, failed: true })).toBe('failed');
    expect(captchaView({ ...base, failed: true, token: 'abc' })).toBe('failed');
  });

  it('reports a silent block once it has been slow, but never when a token exists', () => {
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

  it('waits a sensible time before calling it slow', () => {
    expect(CAPTCHA_SLOW_MS).toBeGreaterThanOrEqual(5000);
    expect(CAPTCHA_SLOW_MS).toBeLessThanOrEqual(20000);
  });
});
