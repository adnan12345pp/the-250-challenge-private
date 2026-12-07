export const SHARE_PRICE = 250;
// The minimum is a client rule (decisions item 46); the database and the RPCs still accept 2 characters.
export const MIN_NAME_LENGTH = 3;
export const MAX_NAME_LENGTH = 100;
export const MAX_CARE_OF_LENGTH = 100;

// savedName: when editing, an UNCHANGED saved name is not held to the minimum, so a member saved with a shorter
// name can still change the C/o.
export function validateFullName(
  name: string,
  savedName?: string,
): { ok: true; value: string } | { ok: false; reason: 'too_short' | 'too_long' } {
  const value = name.trim();
  const length = [...value].length;
  if (length < MIN_NAME_LENGTH && !(length > 0 && value === savedName?.trim())) return { ok: false, reason: 'too_short' };
  if (length > MAX_NAME_LENGTH) return { ok: false, reason: 'too_long' };
  return { ok: true, value };
}

// Care-of is optional: empty text becomes null.
export function validateCareOf(
  text: string,
): { ok: true; value: string | null } | { ok: false; reason: 'too_long' } {
  const value = text.trim();
  if (value === '') return { ok: true, value: null };
  if ([...value].length > MAX_CARE_OF_LENGTH) return { ok: false, reason: 'too_long' };
  return { ok: true, value };
}

export function validateShares(
  shares: number,
  remaining: number,
): { ok: true } | { ok: false; reason: 'none_available' | 'below_min' | 'above_remaining' } {
  if (remaining < 1) return { ok: false, reason: 'none_available' };
  if (!Number.isInteger(shares) || shares < 1) return { ok: false, reason: 'below_min' };
  if (shares > remaining) return { ok: false, reason: 'above_remaining' };
  return { ok: true };
}

export function monthlyAmount(shares: number): number {
  return shares * SHARE_PRICE;
}
