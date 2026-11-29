// Thin wrappers around the Supabase auth calls and the two RPCs used by the auth screens.
// Only the publishable key is used; nothing here logs passwords or tokens.
import { getSupabase } from '../../lib/supabase';
import { mapAuthError, mapRegisterError, type AuthErrorKey } from './errors';
import { mustChangePassword } from './mustChange';

export type AuthResult<T> = { ok: true; data: T } | { ok: false; key: AuthErrorKey };

function fail<T>(error: unknown): AuthResult<T> {
  return { ok: false, key: mapAuthError(error) };
}

// captchaToken: Turnstile token (single use); undefined when no CAPTCHA widget is configured.
export async function signUpWithPhone(
  phone: string,
  password: string,
  captchaToken?: string | null,
): Promise<AuthResult<{ sessionStarted: boolean }>> {
  try {
    const { data, error } = await getSupabase().auth.signUp({
      phone,
      password,
      options: captchaToken ? { captchaToken } : undefined,
    });
    if (error) return fail(error);
    return { ok: true, data: { sessionStarted: data.session !== null } };
  } catch (error) {
    return fail(error);
  }
}

// Used for signup confirmation and for the forgot-password code (both are SMS OTPs).
export async function verifyPhoneOtp(phone: string, token: string): Promise<AuthResult<null>> {
  try {
    const { error } = await getSupabase().auth.verifyOtp({ phone, token, type: 'sms' });
    if (error) return fail(error);
    return { ok: true, data: null };
  } catch (error) {
    return fail(error);
  }
}

export async function resendSignupOtp(phone: string): Promise<AuthResult<null>> {
  try {
    const { error } = await getSupabase().auth.resend({ type: 'sms', phone });
    if (error) return fail(error);
    return { ok: true, data: null };
  } catch (error) {
    return fail(error);
  }
}

export async function signInWithPhonePassword(
  phone: string,
  password: string,
  captchaToken?: string | null,
): Promise<AuthResult<{ mustChangePassword: boolean }>> {
  try {
    const { data, error } = await getSupabase().auth.signInWithPassword({
      phone,
      password,
      options: captchaToken ? { captchaToken } : undefined,
    });
    if (error) return fail(error);
    return { ok: true, data: { mustChangePassword: mustChangePassword(data.user) } };
  } catch (error) {
    return fail(error);
  }
}

// Used after an admin reset: sets the new password and clears the must-change flag in one call.
export async function completePasswordChange(password: string): Promise<AuthResult<null>> {
  try {
    const { error } = await getSupabase().auth.updateUser({ password, data: { must_change_password: false } });
    if (error) return fail(error);
    return { ok: true, data: null };
  } catch (error) {
    return fail(error);
  }
}

// Fails closed: any error means "not an admin".
export async function fetchIsAdmin(): Promise<boolean> {
  try {
    const { data, error } = await getSupabase().rpc('is_admin');
    if (error) return false;
    return data === true;
  } catch {
    return false;
  }
}

export interface RegisterProfileInput {
  fullName: string;
  careOf: string | null;
  phone: string | null; // +91XXXXXXXXXX (the account phone)
  shares: number;
}

export type RegisterOutcome =
  | { ok: true }
  | { ok: false; kind: 'capacity' | 'maxProfiles' | 'loginInactive' | 'duplicateMember' | 'network' | 'generic' };

export async function registerDonorProfile(input: RegisterProfileInput): Promise<RegisterOutcome> {
  try {
    const { error } = await getSupabase().rpc('register_donor_profile', {
      p_full_name: input.fullName,
      p_care_of: input.careOf,
      p_phone_number: input.phone,
      p_shares_count: input.shares,
      p_commitment_accepted: true,
    });
    if (error) return { ok: false, kind: mapRegisterError(error) };
    return { ok: true };
  } catch (error) {
    return { ok: false, kind: mapRegisterError(error) };
  }
}

// Rows are limited by RLS to the signed-in account, so any row means "has a profile".
// Throws when the check itself fails.
export async function hasAnyProfile(): Promise<boolean> {
  const { data, error } = await getSupabase().from('donor_profiles').select('id').limit(1);
  if (error) throw new Error(error.message);
  return Array.isArray(data) && data.length > 0;
}

// register_donor_profile is not idempotent. After any earlier attempt, check first whether the
// profile already exists (a timeout may have hidden a success) so a retry never creates a duplicate.
export async function registerProfileSafely(input: RegisterProfileInput, isRetry: boolean): Promise<RegisterOutcome> {
  if (isRetry) {
    try {
      if (await hasAnyProfile()) return { ok: true };
    } catch {
      return { ok: false, kind: 'generic' };
    }
  }
  return registerDonorProfile(input);
}

// Forgot password: send a code to an existing account only.
export async function requestResetOtp(phone: string): Promise<AuthResult<null>> {
  try {
    const { error } = await getSupabase().auth.signInWithOtp({ phone, options: { shouldCreateUser: false } });
    if (error) return fail(error);
    return { ok: true, data: null };
  } catch (error) {
    return fail(error);
  }
}

export async function updatePassword(password: string): Promise<AuthResult<null>> {
  try {
    const { error } = await getSupabase().auth.updateUser({ password });
    if (error) return fail(error);
    return { ok: true, data: null };
  } catch (error) {
    return fail(error);
  }
}

export async function signOutUser(): Promise<void> {
  try {
    await getSupabase().auth.signOut();
  } catch {
    // The local session is cleared by supabase-js even if the server call fails.
  }
}
