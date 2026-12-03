import { SHARE_PRICE } from '../auth/validation';

// The guest page invites a guest to join as a monthly donor when the chosen amount is at least one share.
// `amount` is the effective guest amount in rupees (null = none or not valid); `dismissed` lives in memory only.
export function shouldShowMonthlyNudge(amount: number | null, dismissed: boolean): boolean {
  return !dismissed && amount !== null && Number.isFinite(amount) && amount >= SHARE_PRICE;
}
