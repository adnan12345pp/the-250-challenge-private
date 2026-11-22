// Release login: what a release would touch (admin_login_impact) and how the admin confirms it. Pure functions.
import { toNumber } from './queue';

export interface ImpactProfile {
  profile_id: string;
  full_name: string;
  care_of: string | null;
  status: 'ACTIVE' | 'DEACTIVATION_SCHEDULED' | 'DEACTIVATED';
  shares: number | null;
}

export interface ClaimCounts {
  PENDING: number;
  VERIFIED: number;
  REJECTED: number;
  REVERSED: number;
}

export interface LoginImpact {
  has_login: boolean;
  // the real login number (for the typed confirmation) and the masked one (as the audit row stores it)
  login_phone: string | null;
  login_phone_masked: string | null;
  login_created_at: string | null;
  last_sign_in_at: string | null;
  profiles: readonly ImpactProfile[];
  claim_counts: ClaimCounts;
  verified_count: number;
  verified_total: number;
  active_shares: number;
  // false while any claim is PENDING (verify or reject it first)
  can_release: boolean;
  // true when the login has verified payments: the admin must tick the override
  needs_override: boolean;
}

const PROFILE_STATUSES: readonly string[] = ['ACTIVE', 'DEACTIVATION_SCHEDULED', 'DEACTIVATED'];

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function nullableString(value: unknown, what: string): string | null {
  if (value === null || value === undefined) return null;
  if (typeof value !== 'string') throw new Error(`Unexpected response shape: ${what}`);
  return value;
}

function count(value: unknown, what: string): number {
  const n = toNumber(value);
  if (n === null) throw new Error(`Unexpected response shape: ${what}`);
  return n;
}

function parseProfile(raw: unknown): ImpactProfile {
  if (
    !isRecord(raw) ||
    typeof raw.profile_id !== 'string' ||
    typeof raw.full_name !== 'string' ||
    typeof raw.status !== 'string' ||
    !PROFILE_STATUSES.includes(raw.status)
  ) {
    throw new Error('Unexpected response shape: impact profile');
  }
  return {
    profile_id: raw.profile_id,
    full_name: raw.full_name,
    care_of: nullableString(raw.care_of, 'care_of'),
    status: raw.status as ImpactProfile['status'],
    shares: toNumber(raw.shares),
  };
}

export function parseImpact(data: unknown): LoginImpact {
  if (!isRecord(data) || typeof data.has_login !== 'boolean' || !Array.isArray(data.profiles) || !isRecord(data.claim_counts)) {
    throw new Error('Unexpected response shape: impact');
  }
  const c = data.claim_counts;
  return {
    has_login: data.has_login,
    login_phone: nullableString(data.login_phone, 'login_phone'),
    login_phone_masked: nullableString(data.login_phone_masked, 'login_phone_masked'),
    login_created_at: nullableString(data.login_created_at, 'login_created_at'),
    last_sign_in_at: nullableString(data.last_sign_in_at, 'last_sign_in_at'),
    profiles: data.profiles.map(parseProfile),
    claim_counts: {
      PENDING: count(c.PENDING, 'PENDING'),
      VERIFIED: count(c.VERIFIED, 'VERIFIED'),
      REJECTED: count(c.REJECTED, 'REJECTED'),
      REVERSED: count(c.REVERSED, 'REVERSED'),
    },
    verified_count: count(data.verified_count, 'verified_count'),
    verified_total: count(data.verified_total, 'verified_total'),
    active_shares: count(data.active_shares, 'active_shares'),
    can_release: data.can_release === true,
    needs_override: data.needs_override === true,
  };
}

function digits(text: string): string {
  return text.replace(/\D/g, '');
}

// The admin types the phone number to confirm. "+91 98765 43101", "919876543101" and "9876543101" all match the
// same login: the comparison uses the last 10 digits. Fewer than 10 typed digits never match.
export function phoneMatches(typed: string, expected: string | null): boolean {
  if (expected === null) return false;
  const a = digits(typed);
  const b = digits(expected);
  if (a.length < 10 || b.length < 10) return false;
  return a.slice(-10) === b.slice(-10);
}

// The phone to type: the real login number, or the profile's own number when the login has none.
export function expectedPhone(impact: LoginImpact, profilePhone: string | null): string | null {
  return impact.login_phone ?? profilePhone;
}

export interface ConfirmState {
  typedOk: boolean;
  overrideOk: boolean;
  canConfirm: boolean;
}

// The release button is enabled only when: nothing is pending, the typed number matches, and (when the login has
// verified payments) the override is ticked.
export function confirmState(impact: LoginImpact, profilePhone: string | null, typed: string, overrideTicked: boolean): ConfirmState {
  const typedOk = phoneMatches(typed, expectedPhone(impact, profilePhone));
  const overrideOk = !impact.needs_override || overrideTicked;
  return { typedOk, overrideOk, canConfirm: impact.has_login && impact.can_release && typedOk && overrideOk };
}
