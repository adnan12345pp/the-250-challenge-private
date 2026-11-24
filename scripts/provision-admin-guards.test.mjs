import { describe, expect, it } from 'vitest';
import gitignore from '../.gitignore?raw';
import script from './provision-admin.mjs?raw';
import {
  checkAdminPhone,
  checkConfirmedRef,
  checkSecretKey,
  checkSupabaseUrl,
  checkTempPassword,
  parseEnvText,
  readConfig,
} from './provision-admin-guards.mjs';

const REF = 'abcdefghij';
const GOOD_ENV = {
  SUPABASE_URL: `https://${REF}.supabase.co`,
  SUPABASE_SECRET_KEY: 'sb_secret_abcdefghijklmnop',
  ADMIN_PHONE: '+919876543210',
  ADMIN_TEMP_PASSWORD: 'correct-horse-battery',
};

describe('checkSupabaseUrl', () => {
  it('accepts a hosted project URL and returns its ref', () => {
    const result = checkSupabaseUrl(`https://${REF}.supabase.co`);
    expect(result).toMatchObject({ ok: true, ref: REF, host: `${REF}.supabase.co` });
    expect(checkSupabaseUrl(`https://${REF}.supabase.co/`).ok).toBe(true);
  });

  it('refuses local, plain-http and look-alike hosts', () => {
    const bad = [
      'http://127.0.0.1:54321',
      'http://localhost:54321',
      `http://${REF}.supabase.co`,
      'https://example.com',
      `https://${REF}.supabase.co.evil.com`,
      `https://evil.com/${REF}.supabase.co`,
      `https://evil.com?x=${REF}.supabase.co`,
      `https://${REF}.supabase.co@evil.com`,
      `https://user:pw@${REF}.supabase.co`,
      `https://${REF}.supabase.co:8443`,
      'https://supabase.co',
      'https://a.b.supabase.co',
      `https://${REF}.supabase.in`,
      'not a url',
      '',
    ];
    for (const value of bad) expect(checkSupabaseUrl(value).ok, value).toBe(false);
    expect(checkSupabaseUrl(undefined).ok).toBe(false);
  });
});

describe('checkConfirmedRef', () => {
  it('needs --confirm with the matching ref', () => {
    expect(checkConfirmedRef(['--confirm', REF], REF).ok).toBe(true);
    expect(checkConfirmedRef([], REF).ok).toBe(false);
    expect(checkConfirmedRef(['--confirm'], REF).ok).toBe(false);
    expect(checkConfirmedRef(['--confirm', 'otherproject'], REF).ok).toBe(false);
  });
});

describe('checkSecretKey', () => {
  it('accepts a new-style secret key and a legacy JWT, refuses a publishable key and junk', () => {
    expect(checkSecretKey('sb_secret_abc123').ok).toBe(true);
    expect(checkSecretKey('eyJhbGciOi.eyJyb2xlIjoi.c2lnbmF0dXJl').ok).toBe(true);
    expect(checkSecretKey('sb_publishable_abc123').ok).toBe(false);
    expect(checkSecretKey('hello').ok).toBe(false);
    expect(checkSecretKey('').ok).toBe(false);
    expect(checkSecretKey(undefined).ok).toBe(false);
  });
});

describe('checkAdminPhone and checkTempPassword', () => {
  it('wants a +91 mobile number', () => {
    expect(checkAdminPhone('+919876543210').ok).toBe(true);
    for (const value of ['9876543210', '+911234567890', '+91987654321', '+9198765432101', '+919876 543210', undefined]) {
      expect(checkAdminPhone(value).ok, String(value)).toBe(false);
    }
  });

  it('wants a long, non-trivial temporary password', () => {
    expect(checkTempPassword('correct-horse-battery').ok).toBe(true);
    expect(checkTempPassword('short').ok).toBe(false);
    expect(checkTempPassword('aaaaaaaaaaaaaaaa').ok).toBe(false);
    expect(checkTempPassword(' leading-space-password').ok).toBe(false);
    expect(checkTempPassword(undefined).ok).toBe(false);
  });
});

describe('parseEnvText', () => {
  it('reads KEY=value lines, comments and quotes', () => {
    const parsed = parseEnvText('# note\r\nA=1\nB = "two words"\nC=\'x\'\n\nD=a=b\nbad line\n');
    expect(parsed).toEqual({ A: '1', B: 'two words', C: 'x', D: 'a=b' });
  });
});

describe('readConfig', () => {
  const args = ['--confirm', REF];

  it('passes a complete, matching setup', () => {
    const result = readConfig(GOOD_ENV, args);
    expect(result.ok).toBe(true);
    expect(result.config).toMatchObject({ origin: `https://${REF}.supabase.co`, ref: REF, phone: '+919876543210' });
  });

  it('stops at the first problem and its message never contains a secret value', () => {
    const cases = [
      { env: { ...GOOD_ENV, SUPABASE_URL: 'http://127.0.0.1:54321' }, args },
      { env: GOOD_ENV, args: [] },
      { env: GOOD_ENV, args: ['--confirm', 'wrong'] },
      { env: { ...GOOD_ENV, SUPABASE_SECRET_KEY: 'nope' }, args },
      { env: { ...GOOD_ENV, ADMIN_PHONE: '123' }, args },
      { env: { ...GOOD_ENV, ADMIN_TEMP_PASSWORD: 'short' }, args },
    ];
    for (const c of cases) {
      const result = readConfig(c.env, c.args);
      expect(result.ok).toBe(false);
      expect(result.reason).not.toContain(GOOD_ENV.SUPABASE_SECRET_KEY);
      expect(result.reason).not.toContain(GOOD_ENV.ADMIN_TEMP_PASSWORD);
    }
  });
});

describe('the script file', () => {
  it('reads its secrets from a file that git ignores', () => {
    expect(gitignore).toMatch(/^\.env\.\*\.local$/m);
    expect(script).toContain("'.env.provision.local'");
    // ".env.provision.local" matches the ".env.*.local" rule
    expect(/^\.env\..+\.local$/.test('.env.provision.local')).toBe(true);
  });

  it('never prints the password or the key', () => {
    const printed = script
      .split('\n')
      .filter((line) => /console\.(log|error)|fail\(/.test(line))
      .join('\n');
    expect(printed).not.toMatch(/\$\{\s*(secretKey|password)\s*\}/);
    // a variable passed as an argument, as opposed to the word inside a message
    expect(printed).not.toMatch(/(console\.(log|error)|fail)\(\s*(secretKey|password)\b/);
    expect(printed).not.toMatch(/,\s*(secretKey|password)\s*\)/);
  });

  it('uses only the guarded configuration, no other URL source', () => {
    expect(script).not.toMatch(/VITE_SUPABASE_URL|127\.0\.0\.1|localhost/);
    expect(script).toContain('readConfig(');
  });
});
