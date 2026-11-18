// Temporary password for an admin reset. Pure helper (no Deno-specific APIs) so it can be unit tested.
// Alphabet without look-alike characters (no 0 O o 1 l I).
export const TEMP_PASSWORD_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';

const LIMIT = 256 - (256 % TEMP_PASSWORD_ALPHABET.length); // rejection sampling: no modulo bias

function randomChars(length: number): string {
  let out = '';
  while (out.length < length) {
    const bytes = new Uint8Array(length * 2);
    crypto.getRandomValues(bytes);
    for (const byte of bytes) {
      if (byte < LIMIT && out.length < length) out += TEMP_PASSWORD_ALPHABET[byte % TEMP_PASSWORD_ALPHABET.length];
    }
  }
  return out;
}

// Always contains at least one uppercase letter, one lowercase letter and one digit.
export function generateTempPassword(length = 12): string {
  if (length < 8) throw new Error('Temporary password must be at least 8 characters');
  for (;;) {
    const candidate = randomChars(length);
    if (/[A-Z]/.test(candidate) && /[a-z]/.test(candidate) && /[0-9]/.test(candidate)) return candidate;
  }
}
