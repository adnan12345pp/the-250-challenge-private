import { describe, expect, it } from 'vitest';
import text from '../../public/_headers?raw';

// public/_headers is served by Cloudflare Pages. These checks keep its documented limits and the launch decisions
// (HSTS plain, CSP report-only, no cache on the shell and service worker) from drifting.
const lines = text.split(/\r?\n/);
const rules = lines.filter((line) => line.startsWith('/'));
const headerLines = lines.filter((line) => /^\s+\S/.test(line));

function header(name: string): string[] {
  const wanted = name.toLowerCase();
  return headerLines.map((l) => l.trim()).filter((l) => l.toLowerCase().startsWith(wanted + ':'));
}

describe('public/_headers', () => {
  it('stays inside the Pages limits (100 rules, 2000 characters a line)', () => {
    expect(rules.length).toBeGreaterThan(0);
    expect(rules.length).toBeLessThanOrEqual(100);
    for (const line of lines) expect(line.length).toBeLessThanOrEqual(2000);
  });

  it('only has indented headers under a path rule (no stray lines)', () => {
    for (const line of lines) {
      if (line.trim() === '' || line.startsWith('#') || line.startsWith('/')) continue;
      expect(line).toMatch(/^\s+[A-Za-z-]+: .+/);
    }
  });

  it('sets HSTS for a year, without includeSubDomains and without preload', () => {
    const [hsts, ...extra] = header('Strict-Transport-Security');
    expect(extra).toHaveLength(0);
    expect(hsts).toContain('max-age=31536000');
    expect(hsts.toLowerCase()).not.toContain('includesubdomains');
    expect(hsts.toLowerCase()).not.toContain('preload');
  });

  it('ships the CSP as report-only first and never as an enforced header', () => {
    expect(header('Content-Security-Policy-Report-Only')).toHaveLength(1);
    expect(header('Content-Security-Policy')).toHaveLength(0);
  });

  it('lets Turnstile and Supabase through and nothing wider than needed', () => {
    const csp = header('Content-Security-Policy-Report-Only')[0];
    expect(csp).toContain("default-src 'self'");
    expect(csp).toMatch(/script-src [^;]*https:\/\/challenges\.cloudflare\.com/);
    expect(csp).toMatch(/frame-src https:\/\/challenges\.cloudflare\.com/);
    expect(csp).toMatch(/connect-src [^;]*https:\/\/\*\.supabase\.co/);
    expect(csp).not.toContain("'unsafe-eval'");
    expect(csp).not.toMatch(/script-src [^;]*'unsafe-inline'/);
  });

  it('never caches the shell or the service worker, and caches hashed assets for good', () => {
    const block = (path: string) => {
      const i = lines.findIndex((l) => l === path);
      expect(i).toBeGreaterThanOrEqual(0);
      return lines[i + 1].trim();
    };
    expect(block('/index.html')).toBe('Cache-Control: no-cache');
    expect(block('/sw.js')).toBe('Cache-Control: no-cache');
    expect(block('/registerSW.js')).toBe('Cache-Control: no-cache');
    expect(block('/manifest.webmanifest')).toBe('Cache-Control: no-cache');
    expect(block('/assets/*')).toContain('immutable');
  });

  it('denies framing and sniffing', () => {
    expect(header('X-Frame-Options')).toEqual(['X-Frame-Options: DENY']);
    expect(header('X-Content-Type-Options')).toEqual(['X-Content-Type-Options: nosniff']);
  });
});
