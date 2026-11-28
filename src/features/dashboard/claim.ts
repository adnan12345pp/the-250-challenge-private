// Monthly payment claim: reference validation, error mapping and the small flow state machine.
import { isNetworkError } from '../auth/errors';
import type { PaymentStatus } from './status';

// What is kept while the donor types or pastes the UPI transaction ID: ASCII digits only, at most 12. Spaces, letters
// and full-width digits are dropped, so "1234 5678 9012" pasted from a UPI app becomes 123456789012.
export function digitsOnly12(value: string): string {
  return value.replace(/[^0-9]/g, '').slice(0, 12);
}

// Optional UPI reference (UTR). Empty is fine; otherwise exactly 12 digits.
export function validateUpiReference(input: string): { ok: true; value: string | null } | { ok: false } {
  const trimmed = input.trim();
  if (trimmed === '') return { ok: true, value: null };
  if (/^[0-9]{12}$/.test(trimmed)) return { ok: true, value: trimmed };
  return { ok: false };
}

export type ClaimErrorKey = 'alreadySubmitted' | 'duplicateReference' | 'notOpen' | 'network' | 'generic';

// submit_payment_claim raises these messages. The "reference already used or a claim already exists"
// one is ambiguous (see resolveDuplicate) and is reported as duplicateReference until resolved.
export function mapClaimError(error: unknown): ClaimErrorKey {
  const message =
    typeof error === 'object' && error !== null && typeof (error as { message?: unknown }).message === 'string'
      ? (error as { message: string }).message
      : '';
  if (/pending or verified payment claim already exists/i.test(message)) return 'alreadySubmitted';
  if (/transaction reference has already been used or a claim already exists/i.test(message)) {
    return 'duplicateReference';
  }
  if (/not active or initialized for payments|no commitment snapshot found/i.test(message)) return 'notOpen';
  if (isNetworkError(error)) return 'network';
  return 'generic';
}

// After the ambiguous duplicate error, the refreshed status decides: PENDING or VERIFIED means a claim
// already exists for this month; anything else means the transaction ID itself was already used.
export function resolveDuplicate(freshStatus: PaymentStatus | null): 'alreadySubmitted' | 'duplicateReference' {
  return freshStatus === 'PENDING' || freshStatus === 'VERIFIED' ? 'alreadySubmitted' : 'duplicateReference';
}

export type ClaimFlow = { step: 'idle' | 'form' | 'submitting'; error: ClaimErrorKey | null };

export type ClaimAction =
  | { type: 'open' }
  | { type: 'cancel' }
  | { type: 'submit' }
  | { type: 'fail'; error: ClaimErrorKey }
  | { type: 'success' };

export const initialClaimFlow: ClaimFlow = { step: 'idle', error: null };

export function claimReducer(state: ClaimFlow, action: ClaimAction): ClaimFlow {
  switch (action.type) {
    case 'open':
      return state.step === 'idle' ? { step: 'form', error: null } : state;
    case 'cancel':
      return state.step === 'form' ? initialClaimFlow : state;
    case 'submit':
      return state.step === 'form' ? { step: 'submitting', error: null } : state;
    case 'fail':
      return state.step === 'submitting' ? { step: 'form', error: action.error } : state;
    case 'success':
      return state.step === 'submitting' ? initialClaimFlow : state;
  }
}
