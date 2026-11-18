// Indian mobile numbers: 10 digits starting 6-9, optional leading +91 or 0. Output is +91XXXXXXXXXX.

export type PhoneResult = { ok: true; e164: string } | { ok: false; reason: 'empty' | 'invalid' };

export function normalizeIndianPhone(input: string): PhoneResult {
  const compact = input.replace(/[\s\-()]/g, '');
  if (compact === '') return { ok: false, reason: 'empty' };

  let digits = compact;
  if (compact.startsWith('+91')) digits = compact.slice(3);
  else if (compact.startsWith('0')) digits = compact.slice(1);

  if (!/^[6-9][0-9]{9}$/.test(digits)) return { ok: false, reason: 'invalid' };
  return { ok: true, e164: `+91${digits}` };
}

// Supabase stores phone numbers without the leading "+"; turn that back into +91XXXXXXXXXX form.
export function e164FromAuthPhone(authPhone: string | null | undefined): string | null {
  const trimmed = authPhone?.trim();
  if (!trimmed) return null;
  return trimmed.startsWith('+') ? trimmed : `+${trimmed}`;
}

// "+919876543210" -> "+91 98765 43210"; anything else is returned unchanged.
export function formatPhoneDisplay(e164: string): string {
  const match = /^\+91([0-9]{5})([0-9]{5})$/.exec(e164);
  return match ? `+91 ${match[1]} ${match[2]}` : e164;
}
