export const MIN_PASSWORD_LENGTH = 8;
export const MAX_PASSWORD_BYTES = 72; // bcrypt limit used by the auth server

export type PasswordCheck =
  | { ok: true }
  | { ok: false; reason: 'empty' | 'too_short' | 'too_long' | 'mismatch' };

export function validatePassword(password: string, confirm?: string): PasswordCheck {
  if (password === '') return { ok: false, reason: 'empty' };
  if ([...password].length < MIN_PASSWORD_LENGTH) return { ok: false, reason: 'too_short' };
  if (new TextEncoder().encode(password).length > MAX_PASSWORD_BYTES) return { ok: false, reason: 'too_long' };
  if (confirm !== undefined && confirm !== password) return { ok: false, reason: 'mismatch' };
  return { ok: true };
}
