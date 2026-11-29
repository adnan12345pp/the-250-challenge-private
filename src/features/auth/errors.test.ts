import { describe, expect, it } from 'vitest';
import { mapAuthError, mapRegisterError } from './errors';

describe('mapAuthError by code', () => {
  it.each([
    ['invalid_credentials', 'invalidCredentials'],
    ['otp_expired', 'otpExpired'],
    ['phone_exists', 'phoneExists'],
    ['user_already_exists', 'phoneExists'],
    ['over_sms_send_rate_limit', 'smsRateLimit'],
    ['over_request_rate_limit', 'smsRateLimit'],
    ['weak_password', 'weakPassword'],
    ['same_password', 'samePassword'],
    ['captcha_failed', 'captchaFailed'],
  ])('%s -> %s', (code, key) => {
    expect(mapAuthError({ code, message: 'whatever', status: 400 })).toBe(key);
  });

  it('prefers the code over the message', () => {
    expect(mapAuthError({ code: 'otp_expired', message: 'Invalid login credentials' })).toBe('otpExpired');
  });
});

describe('mapAuthError fallbacks', () => {
  it('uses the message when there is no code', () => {
    expect(mapAuthError({ message: 'Invalid login credentials' })).toBe('invalidCredentials');
    expect(mapAuthError({ message: 'Token has expired or is invalid' })).toBe('otpExpired');
    expect(mapAuthError({ message: 'User already registered' })).toBe('phoneExists');
    expect(mapAuthError({ message: 'SMS rate limit exceeded' })).toBe('smsRateLimit');
    expect(mapAuthError({ message: 'New password should be different from the old password.' })).toBe('samePassword');
  });

  it('treats HTTP 429 as a rate limit', () => {
    expect(mapAuthError({ status: 429, message: 'slow down' })).toBe('smsRateLimit');
  });

  it('recognises network failures', () => {
    expect(mapAuthError({ name: 'AuthRetryableFetchError', message: 'x', status: 0 })).toBe('network');
    expect(mapAuthError({ status: 0, message: 'x' })).toBe('network');
    expect(mapAuthError(new TypeError('Failed to fetch'))).toBe('network');
  });

  it('falls back to generic', () => {
    expect(mapAuthError({ code: 'something_new', message: 'odd', status: 500 })).toBe('generic');
    expect(mapAuthError(new Error('boom'))).toBe('generic');
    expect(mapAuthError(null)).toBe('generic');
    expect(mapAuthError(undefined)).toBe('generic');
    expect(mapAuthError('text')).toBe('generic');
  });
});

describe('mapRegisterError', () => {
  it('detects both capacity messages', () => {
    expect(mapRegisterError({ message: 'Not enough shares available. Remaining: 5.' })).toBe('capacity');
    expect(mapRegisterError({ message: 'Not enough shares available for next month. Remaining: 0.' })).toBe('capacity');
  });

  it('detects the profile limit', () => {
    expect(mapRegisterError({ message: 'Profile limit reached: at most 10 donor profiles per login.' })).toBe('maxProfiles');
  });

  it('detects a released or banned login (stale session)', () => {
    expect(mapRegisterError({ message: 'This login is no longer active. Please contact the Trust office.' })).toBe('loginInactive');
  });

  it('detects a family member who is already on the login', () => {
    expect(mapRegisterError({ message: 'This family member is already on your login.' })).toBe('duplicateMember');
  });

  it('detects network errors', () => {
    expect(mapRegisterError(new TypeError('Failed to fetch'))).toBe('network');
  });

  it('treats other errors as generic', () => {
    expect(mapRegisterError({ message: 'Name must be at least 2 characters.' })).toBe('generic');
    expect(mapRegisterError(null)).toBe('generic');
  });
});
