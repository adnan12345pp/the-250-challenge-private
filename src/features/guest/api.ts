// Read-only data for the guest dashboard. Both RPCs are callable by the anonymous role.
import { getSupabase } from '../../lib/supabase';

export interface PublicStats {
  trust_name: string;
  target_monthly_amount: number;
  max_shares: number;
  shares_taken: number;
  shares_remaining: number;
  total_participants: number;
}

export interface GuestUpiInfo {
  upi_id: string;
  upi_qr_url: string;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function isNonEmptyString(value: unknown): value is string {
  return typeof value === 'string' && value.trim() !== '';
}

function isFiniteNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

// get_public_campaign_stats returns ONE jsonb object.
export function parsePublicStats(data: unknown): PublicStats {
  if (!isRecord(data)) throw new Error('Unexpected response shape: stats');
  const { trust_name, target_monthly_amount, max_shares, shares_taken, shares_remaining, total_participants } = data;
  if (
    !isNonEmptyString(trust_name) ||
    !isFiniteNumber(target_monthly_amount) ||
    !isFiniteNumber(max_shares) ||
    !isFiniteNumber(shares_taken) ||
    !isFiniteNumber(shares_remaining) ||
    !isFiniteNumber(total_participants) ||
    max_shares <= 0
  ) {
    throw new Error('Unexpected response shape: stats');
  }
  return { trust_name, target_monthly_amount, max_shares, shares_taken, shares_remaining, total_participants };
}

// get_guest_upi_info returns an ARRAY of rows; the first row is used.
export function parseGuestUpiInfo(data: unknown): GuestUpiInfo {
  if (!Array.isArray(data)) throw new Error('Unexpected response shape: UPI info');
  const row: unknown = data[0];
  if (row === undefined) throw new Error('No UPI details are configured');
  if (!isRecord(row) || !isNonEmptyString(row.upi_id) || !isNonEmptyString(row.upi_qr_url)) {
    throw new Error('Unexpected response shape: UPI info');
  }
  return { upi_id: row.upi_id, upi_qr_url: row.upi_qr_url };
}

export async function getPublicStats(): Promise<PublicStats> {
  const { data, error } = await getSupabase().rpc('get_public_campaign_stats');
  if (error) throw new Error(error.message);
  return parsePublicStats(data);
}

export async function getGuestUpiInfo(): Promise<GuestUpiInfo> {
  const { data, error } = await getSupabase().rpc('get_guest_upi_info');
  if (error) throw new Error(error.message);
  return parseGuestUpiInfo(data);
}
