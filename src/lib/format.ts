// Number formatting helpers (Indian digit grouping).

const numberFormat = new Intl.NumberFormat('en-IN');

export function formatNumber(value: number): string {
  return numberFormat.format(value);
}

// "1 share" / "2 shares" (Indian digit grouping for large numbers).
export function formatShares(value: number): string {
  return `${numberFormat.format(value)} ${value === 1 ? 'share' : 'shares'}`;
}

export function formatRupees(value: number): string {
  return `₹${numberFormat.format(value)}`;
}

// Whole-number percentage of part/total, clamped to 0-100. A non-positive total gives 0.
export function percentOf(part: number, total: number): number {
  if (!Number.isFinite(part) || !Number.isFinite(total) || total <= 0) return 0;
  return Math.min(100, Math.max(0, Math.round((part / total) * 100)));
}
