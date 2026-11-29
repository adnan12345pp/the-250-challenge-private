// Maps supabase-js / PostgREST errors to copy keys (copy.auth.errors.<key>).

export type AuthErrorKey =
  | 'invalidCredentials'
  | 'otpExpired'
  | 'phoneExists'
  | 'smsRateLimit'
  | 'weakPassword'
  | 'samePassword'
  | 'captchaFailed'
  | 'maxProfiles'
  | 'loginInactive'
  | 'duplicateMember'
  | 'signupUnavailable'
  | 'network'
  | 'generic';

interface ErrorLike {
  code?: unknown;
  message?: unknown;
  status?: unknown;
  name?: unknown;
}

function read(error: unknown): { code: string; message: string; status: number | undefined; name: string } | null {
  if (typeof error !== 'object' || error === null) return null;
  const e = error as ErrorLike;
  return {
    code: typeof e.code === 'string' ? e.code : '',
    message: typeof e.message === 'string' ? e.message : '',
    status: typeof e.status === 'number' ? e.status : undefined,
    name: typeof e.name === 'string' ? e.name : '',
  };
}

function isNetwork(e: { message: string; status: number | undefined; name: string }): boolean {
  return (
    e.name === 'AuthRetryableFetchError' ||
    e.status === 0 ||
    /failed to fetch|networkerror|network request failed|load failed/i.test(e.message)
  );
}

export function isNetworkError(error: unknown): boolean {
  const e = read(error);
  return e !== null && isNetwork(e);
}

export function mapAuthError(error: unknown): AuthErrorKey {
  const e = read(error);
  if (!e) return 'generic';

  switch (e.code) {
    case 'invalid_credentials':
      return 'invalidCredentials';
    case 'otp_expired':
      return 'otpExpired';
    case 'phone_exists':
    case 'user_already_exists':
      return 'phoneExists';
    case 'over_sms_send_rate_limit':
    case 'over_request_rate_limit':
      return 'smsRateLimit';
    case 'weak_password':
      return 'weakPassword';
    case 'same_password':
      return 'samePassword';
    case 'captcha_failed':
      return 'captchaFailed';
  }

  if (isNetwork(e)) return 'network';
  if (e.status === 429) return 'smsRateLimit';

  if (/invalid login credentials/i.test(e.message)) return 'invalidCredentials';
  if (/token has expired or is invalid/i.test(e.message)) return 'otpExpired';
  if (/already registered/i.test(e.message)) return 'phoneExists';
  if (/rate limit/i.test(e.message)) return 'smsRateLimit';
  if (/different from the old password/i.test(e.message)) return 'samePassword';

  return 'generic';
}

export function mapRegisterError(
  error: unknown,
): 'capacity' | 'maxProfiles' | 'loginInactive' | 'duplicateMember' | 'network' | 'generic' {
  const e = read(error);
  if (!e) return 'generic';
  if (/not enough shares available/i.test(e.message)) return 'capacity';
  if (/profile limit reached/i.test(e.message)) return 'maxProfiles';
  // a login the Trust office released (or banned): its old session can no longer register profiles
  if (/login is no longer active/i.test(e.message)) return 'loginInactive';
  // the same person (normalized name and C/o) is already on this login
  if (/already on your login/i.test(e.message)) return 'duplicateMember';
  if (isNetwork(e)) return 'network';
  return 'generic';
}
