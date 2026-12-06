// Client-side password rules (decisions item 44). Friction, not a security boundary: signUp and updateUser are
// called straight from the browser, so the server (Supabase Auth, minimum length only) is the real floor.
export const MIN_PASSWORD_LENGTH_DONOR = 6;
export const MIN_PASSWORD_LENGTH_ADMIN = 10;
export const MAX_PASSWORD_BYTES = 72; // bcrypt limit used by the auth server

export type PasswordRole = 'donor' | 'admin';
export type PasswordFailure = 'empty' | 'too_short' | 'too_long' | 'common' | 'mismatch';

export type PasswordCheck = { ok: true } | { ok: false; reason: PasswordFailure };

export interface PasswordContext {
  role?: PasswordRole;
  // The person's own mobile number in any form (+919876543210, 919876543210, 9876543210). Optional.
  phone?: string | null;
}

export function minPasswordLength(role: PasswordRole = 'donor'): number {
  return role === 'admin' ? MIN_PASSWORD_LENGTH_ADMIN : MIN_PASSWORD_LENGTH_DONOR;
}

// Compared case-insensitively, against the whole password.
const COMMON_PASSWORDS: ReadonlySet<string> = new Set([
  '000000',
  '111111',
  '123456',
  '654321',
  '123123',
  '112233',
  '121212',
  'password',
  'qwerty',
]);

// One character repeated: 111111, aaaaaa (case-insensitive).
function isOneCharacterRepeated(password: string): boolean {
  const chars = [...password.toLowerCase()];
  return chars.length >= 2 && chars.every((char) => char === chars[0]);
}

// Digits only, every digit one step up or one step down from the one before, 6 digits or more:
// 123456, 1234567, 987654321. The step is counted modulo 10, so 1234567890 is a run as well.
function isDigitRun(password: string): boolean {
  if (password.length < 6 || !/^[0-9]+$/.test(password)) return false;
  const digits = [...password].map(Number);
  const step = (digits[1] - digits[0] + 10) % 10;
  if (step !== 1 && step !== 9) return false;
  return digits.every((digit, index) => index === 0 || (digit - digits[index - 1] + 10) % 10 === step);
}

// The password contains the person's own 10-digit mobile number (spaces and dashes in the password are ignored,
// so "98765 43210", "+91 98765 43210" and "919876543210" are all caught).
function containsOwnPhone(password: string, phone: string | null | undefined): boolean {
  const digits = (phone ?? '').replace(/\D/g, '');
  if (digits.length < 10) return false;
  return password.replace(/[\s-]/g, '').includes(digits.slice(-10));
}

export function isCommonPassword(password: string, phone?: string | null): boolean {
  return (
    COMMON_PASSWORDS.has(password.toLowerCase()) ||
    isOneCharacterRepeated(password) ||
    isDigitRun(password) ||
    containsOwnPhone(password, phone)
  );
}

// Order of the checks: empty, too short, too long, too common, then the confirmation.
export function validatePassword(password: string, confirm?: string, context: PasswordContext = {}): PasswordCheck {
  if (password === '') return { ok: false, reason: 'empty' };
  if ([...password].length < minPasswordLength(context.role)) return { ok: false, reason: 'too_short' };
  if (new TextEncoder().encode(password).length > MAX_PASSWORD_BYTES) return { ok: false, reason: 'too_long' };
  if (isCommonPassword(password, context.phone)) return { ok: false, reason: 'common' };
  if (confirm !== undefined && confirm !== password) return { ok: false, reason: 'mismatch' };
  return { ok: true };
}
