import { getSupabase } from '../../lib/supabase';
import { HISTORY_PAGE_SIZE, parsePaymentHistory, type PaymentHistory } from './paymentHistory';

// Authenticated RPC: only claims of this login's own members. Throws; the screen shows an error with Retry.
export async function getPaymentHistory(profileId: string | null, month: string | null, offset: number): Promise<PaymentHistory> {
  const { data, error } = await getSupabase().rpc('get_my_payment_history', {
    p_profile_id: profileId,
    p_cycle_id: month,
    p_limit: HISTORY_PAGE_SIZE,
    p_offset: offset,
  });
  if (error) throw new Error(error.message);
  return parsePaymentHistory(data);
}
