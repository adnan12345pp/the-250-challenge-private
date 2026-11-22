// Profiles list (admin_profile_directory): parsing and filters. Pure functions, unit tested.
import { toNumber } from './queue';

export type DirectoryFilter = 'ALL' | 'ACTIVE' | 'DEACTIVATION_SCHEDULED' | 'DEACTIVATED';
export const DIRECTORY_FILTERS: readonly DirectoryFilter[] = ['ALL', 'ACTIVE', 'DEACTIVATION_SCHEDULED', 'DEACTIVATED'];

export type DirectoryStatus = 'ACTIVE' | 'DEACTIVATION_SCHEDULED' | 'DEACTIVATED';
const STATUSES: readonly string[] = ['ACTIVE', 'DEACTIVATION_SCHEDULED', 'DEACTIVATED'];

export interface DirectoryRow {
  profile_id: string;
  full_name: string;
  care_of: string | null;
  phone_number: string | null;
  payment_ref: string | null;
  shares: number | null;
  next_shares: number | null;
  status: DirectoryStatus;
  joined_at: string;
  has_login: boolean;
  // profiles on the same login (0 when the profile has no login)
  login_profile_count: number;
}

export interface DirectoryPage {
  rows: readonly DirectoryRow[];
  total: number;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function nullableString(value: unknown, what: string): string | null {
  if (value === null || value === undefined) return null;
  if (typeof value !== 'string') throw new Error(`Unexpected response shape: ${what}`);
  return value;
}

function parseRow(raw: unknown): DirectoryRow {
  if (!isRecord(raw)) throw new Error('Unexpected response shape: profile row');
  if (
    typeof raw.profile_id !== 'string' ||
    typeof raw.full_name !== 'string' ||
    typeof raw.status !== 'string' ||
    !STATUSES.includes(raw.status) ||
    typeof raw.joined_at !== 'string' ||
    typeof raw.has_login !== 'boolean'
  ) {
    throw new Error('Unexpected response shape: profile row fields');
  }
  return {
    profile_id: raw.profile_id,
    full_name: raw.full_name,
    care_of: nullableString(raw.care_of, 'care_of'),
    phone_number: nullableString(raw.phone_number, 'phone_number'),
    payment_ref: nullableString(raw.payment_ref, 'payment_ref'),
    shares: toNumber(raw.shares),
    next_shares: toNumber(raw.next_shares),
    status: raw.status as DirectoryStatus,
    joined_at: raw.joined_at,
    has_login: raw.has_login,
    login_profile_count: toNumber(raw.login_profile_count) ?? 0,
  };
}

export function parseDirectory(data: unknown): DirectoryPage {
  if (!Array.isArray(data)) throw new Error('Unexpected response shape: profiles');
  const rows = data.map(parseRow);
  const first = data[0];
  const total = isRecord(first) ? (toNumber(first.total_count) ?? rows.length) : 0;
  return { rows, total };
}

// ?status=... in the URL; anything unknown means All
export function parseDirectoryFilter(value: string | null): DirectoryFilter {
  return DIRECTORY_FILTERS.includes(value as DirectoryFilter) ? (value as DirectoryFilter) : 'ALL';
}

export function directoryRpcStatus(filter: DirectoryFilter): string | null {
  return filter === 'ALL' ? null : filter;
}

// "Other profiles on this login" only matters when there is more than one
export function sharesLogin(row: DirectoryRow): boolean {
  return row.has_login && row.login_profile_count > 1;
}
