// Data access for /dashboard. Publishable key only; RLS and the RPCs decide what the user may see.
import { getSupabase } from '../../lib/supabase';
import { parseGuestUpiInfo, type GuestUpiInfo } from '../guest/api';
import { mapClaimError, type ClaimErrorKey } from './claim';
import { parseMyStatus, parseProfiles, type MyStatus, type ProfileSummary } from './status';

// The explicit account_id filter matters: the shared admin account can read every profile through RLS.
export async function listMyProfiles(userId: string): Promise<ProfileSummary[]> {
  const { data, error } = await getSupabase()
    .from('donor_profiles')
    .select('id, full_name, care_of, is_active, deactivated_from_cycle')
    .eq('account_id', userId)
    .order('created_at', { ascending: true });
  if (error) throw new Error(error.message);
  return parseProfiles(data);
}

export async function getMyStatus(profileId: string): Promise<MyStatus> {
  const { data, error } = await getSupabase().rpc('get_my_current_status', { p_profile_id: profileId });
  if (error) throw new Error(error.message);
  return parseMyStatus(data);
}

// Authenticated RPC; only the UPI ID is used by the UI.
export async function getPaymentInstructions(): Promise<GuestUpiInfo> {
  const { data, error } = await getSupabase().rpc('get_payment_instructions');
  if (error) throw new Error(error.message);
  return parseGuestUpiInfo(data);
}

export type SubmitClaimResult = { ok: true } | { ok: false; key: ClaimErrorKey };

export async function submitClaim(input: {
  profileId: string;
  cycleId: string;
  reference: string | null;
}): Promise<SubmitClaimResult> {
  try {
    const { data, error } = await getSupabase().rpc('submit_payment_claim', {
      p_donor_profile_id: input.profileId,
      p_cycle_id: input.cycleId,
      p_payment_method: 'UPI',
      p_reference_no: input.reference,
    });
    if (error) return { ok: false, key: mapClaimError(error) };
    if (typeof data === 'object' && data !== null && (data as { success?: unknown }).success === false) {
      return { ok: false, key: 'generic' };
    }
    return { ok: true };
  } catch (error) {
    return { ok: false, key: mapClaimError(error) };
  }
}
