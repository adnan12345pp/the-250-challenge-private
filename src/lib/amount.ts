// Guest contribution amount rules: whole rupees only, 10 to 100000 inclusive.

export const MIN_AMOUNT = 10;
export const MAX_AMOUNT = 100000;
export const QUICK_AMOUNTS = [10, 20, 30, 50] as const;

export type AmountError = 'empty' | 'not_whole' | 'too_low' | 'too_high';

export type ParsedAmount = { ok: true; rupees: number } | { ok: false; reason: AmountError };

export function parseAmount(text: string): ParsedAmount {
  const trimmed = text.trim();
  if (trimmed === '') return { ok: false, reason: 'empty' };
  if (!/^[0-9]+$/.test(trimmed)) return { ok: false, reason: 'not_whole' };

  const rupees = Number(trimmed);
  if (rupees < MIN_AMOUNT) return { ok: false, reason: 'too_low' };
  if (rupees > MAX_AMOUNT) return { ok: false, reason: 'too_high' };
  return { ok: true, rupees };
}
