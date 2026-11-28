import { describe, expect, it } from 'vitest';
import {
  claimReducer,
  digitsOnly12,
  initialClaimFlow,
  mapClaimError,
  resolveDuplicate,
  validateUpiReference,
  type ClaimFlow,
} from './claim';

describe('validateUpiReference', () => {
  it('accepts an empty reference as "none"', () => {
    expect(validateUpiReference('')).toEqual({ ok: true, value: null });
    expect(validateUpiReference('   ')).toEqual({ ok: true, value: null });
  });

  it('accepts exactly 12 digits and trims the ends', () => {
    expect(validateUpiReference('123456789012')).toEqual({ ok: true, value: '123456789012' });
    expect(validateUpiReference('  123456789012 ')).toEqual({ ok: true, value: '123456789012' });
  });

  it.each(['12345678901', '1234567890123', 'T1234567890AB', '12345 67890 12', '12345678901a', '１２３４５６７８９０１２'])(
    'rejects %s',
    (value) => {
      expect(validateUpiReference(value)).toEqual({ ok: false });
    },
  );
});

describe('digitsOnly12 (what the field keeps while typing or pasting)', () => {
  it.each([
    ['', ''],
    ['123456789012', '123456789012'],
    ['1234 5678 9012', '123456789012'],
    ['1234-5678-9012', '123456789012'],
    ['UTR 123456789012', '123456789012'],
    ['12a34b', '1234'],
    ['１２３４５６７８９０１２', ''],
    ['1234567890123456', '123456789012'],
    ['  7  ', '7'],
  ])('%j becomes %j', (typed, kept) => {
    expect(digitsOnly12(typed)).toBe(kept);
  });

  it('whatever it keeps is either empty or accepted by the existing validation once it has 12 digits', () => {
    for (const typed of ['1234 5678 9012', 'ref: 987654321098 ok', '5']) {
      const kept = digitsOnly12(typed);
      const result = validateUpiReference(kept);
      expect(result.ok).toBe(kept.length === 12 || kept === '');
    }
  });
});

describe('mapClaimError', () => {
  it('maps the already-submitted message', () => {
    expect(mapClaimError({ message: 'A pending or verified payment claim already exists for this cycle.' })).toBe('alreadySubmitted');
  });

  it('reports the ambiguous duplicate message as duplicateReference until resolved', () => {
    expect(
      mapClaimError({ message: 'This transaction reference has already been used or a claim already exists for this cycle.' }),
    ).toBe('duplicateReference');
  });

  it('maps cycle and snapshot problems to notOpen', () => {
    expect(mapClaimError({ message: 'Cycle 2026-11 is not active or initialized for payments.' })).toBe('notOpen');
    expect(mapClaimError({ message: 'No commitment snapshot found for this profile in cycle 2026-11.' })).toBe('notOpen');
  });

  it('detects network errors and falls back to generic', () => {
    expect(mapClaimError(new TypeError('Failed to fetch'))).toBe('network');
    expect(mapClaimError({ message: 'Unauthorized: Invalid, inactive, or unowned donor profile.' })).toBe('generic');
    expect(mapClaimError(null)).toBe('generic');
  });
});

describe('resolveDuplicate', () => {
  it('says a claim already exists when the refreshed status is PENDING or VERIFIED', () => {
    expect(resolveDuplicate('PENDING')).toBe('alreadySubmitted');
    expect(resolveDuplicate('VERIFIED')).toBe('alreadySubmitted');
  });

  it('says the transaction ID was used otherwise', () => {
    expect(resolveDuplicate('NOT_PAID')).toBe('duplicateReference');
    expect(resolveDuplicate('REJECTED')).toBe('duplicateReference');
    expect(resolveDuplicate(null)).toBe('duplicateReference');
  });
});

describe('claimReducer', () => {
  const form: ClaimFlow = { step: 'form', error: null };
  const submitting: ClaimFlow = { step: 'submitting', error: null };

  it('walks idle -> form -> submitting -> idle on success', () => {
    let state = claimReducer(initialClaimFlow, { type: 'open' });
    expect(state).toEqual(form);
    state = claimReducer(state, { type: 'submit' });
    expect(state).toEqual(submitting);
    state = claimReducer(state, { type: 'success' });
    expect(state).toEqual(initialClaimFlow);
  });

  it('returns to the form with the error after a failure', () => {
    expect(claimReducer(submitting, { type: 'fail', error: 'network' })).toEqual({ step: 'form', error: 'network' });
  });

  it('clears an earlier error when submitting again, and can be cancelled', () => {
    expect(claimReducer({ step: 'form', error: 'generic' }, { type: 'submit' })).toEqual(submitting);
    expect(claimReducer({ step: 'form', error: 'generic' }, { type: 'cancel' })).toEqual(initialClaimFlow);
  });

  it('ignores actions that do not fit the current step', () => {
    expect(claimReducer(initialClaimFlow, { type: 'submit' })).toEqual(initialClaimFlow);
    expect(claimReducer(initialClaimFlow, { type: 'success' })).toEqual(initialClaimFlow);
    expect(claimReducer(submitting, { type: 'open' })).toEqual(submitting);
    expect(claimReducer(submitting, { type: 'cancel' })).toEqual(submitting);
    expect(claimReducer(form, { type: 'fail', error: 'generic' })).toEqual(form);
  });
});
