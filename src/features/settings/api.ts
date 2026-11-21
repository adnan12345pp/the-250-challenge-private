import { getSupabase } from '../../lib/supabase';
import { mapLifecycleError, parseLifecycleResult, type LifecycleError, type LifecycleResult } from './lifecycle';
import { mapProfileError, type ProfileErrorKey } from './profileForm';
import { mapShareError, parseShareChangeResult, type ShareChangeResult, type ShareErrorKey } from './shares';

export type RequestShareChangeOutcome =
  | { ok: true; result: ShareChangeResult }
  | { ok: false; error: { key: ShareErrorKey; remaining?: number } };

// request_share_change decides everything (now or next month, capacity); this only calls it.
export async function requestShareChange(profileId: string, shares: number): Promise<RequestShareChangeOutcome> {
  try {
    const { data, error } = await getSupabase().rpc('request_share_change', {
      p_profile_id: profileId,
      p_new_shares: shares,
    });
    if (error) return { ok: false, error: mapShareError(error) };
    return { ok: true, result: parseShareChangeResult(data) };
  } catch (error) {
    return { ok: false, error: mapShareError(error) };
  }
}

export type ProfileOutcome = { ok: true; changed: boolean } | { ok: false; key: ProfileErrorKey };

// update_donor_profile_details: owner only, name and C/o only (phone and payment reference cannot change here).
export async function updateProfileDetails(profileId: string, name: string, careOf: string | null): Promise<ProfileOutcome> {
  try {
    const { data, error } = await getSupabase().rpc('update_donor_profile_details', {
      p_profile_id: profileId,
      p_full_name: name,
      p_care_of: careOf,
    });
    if (error) return { ok: false, key: mapProfileError(error) };
    const changed = typeof data === 'object' && data !== null && (data as { changed?: unknown }).changed === true;
    return { ok: true, changed };
  } catch (error) {
    return { ok: false, key: mapProfileError(error) };
  }
}

export type LifecycleOutcome = { ok: true; result: LifecycleResult } | { ok: false; error: LifecycleError };

async function callLifecycle(fn: 'deactivate_donor_profile' | 'reactivate_donor_profile', profileId: string): Promise<LifecycleOutcome> {
  try {
    const { data, error } = await getSupabase().rpc(fn, { p_profile_id: profileId });
    if (error) return { ok: false, error: mapLifecycleError(error) };
    return { ok: true, result: parseLifecycleResult(data) };
  } catch (error) {
    return { ok: false, error: mapLifecycleError(error) };
  }
}

export function deactivateProfile(profileId: string): Promise<LifecycleOutcome> {
  return callLifecycle('deactivate_donor_profile', profileId);
}

// Also cancels a scheduled deactivation (the RPC decides which of the two it is).
export function reactivateProfile(profileId: string): Promise<LifecycleOutcome> {
  return callLifecycle('reactivate_donor_profile', profileId);
}
