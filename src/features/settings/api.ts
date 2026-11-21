import { getSupabase } from '../../lib/supabase';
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
