import { useReducer, useRef, useState, type FormEvent } from 'react';
import { Card } from '../../components/ui/Card';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { useFormValidation } from '../../lib/formValidation';
import { TextField } from '../auth/TextField';
import { useRemote } from '../guest/hooks';
import { PaymentSection } from '../payments/PaymentSection';
import { getMyStatus, getPaymentInstructions, submitClaim } from './api';
import { claimReducer, digitsOnly12, initialClaimFlow, resolveDuplicate, validateUpiReference } from './claim';
import type { MyStatus, PaymentStatus } from './status';
import '../auth/auth.css';

interface PayCardProps {
  status: MyStatus;
  // Called when the claim was submitted, or turned out to exist already: show the text and refresh.
  onDone: (notice: string) => void;
}

// Payment panel (QR first) and the "Did you pay?" claim flow. Full committed amount only.
export function PayCard({ status, onDone }: PayCardProps) {
  const upi = useRemote(getPaymentInstructions);
  const [flow, dispatch] = useReducer(claimReducer, initialClaimFlow);
  const [reference, setReference] = useState('');
  const [referenceError, setReferenceError] = useState<string | null>(null);
  const locked = useRef(false);
  const validation = useFormValidation(Boolean(referenceError));

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (locked.current || flow.step !== 'form') return;

    const check = validateUpiReference(reference);
    if (!check.ok) {
      setReferenceError(copy.claim.referenceInvalid);
      validation.reportInvalid();
      return;
    }
    setReferenceError(null);
    validation.resetValidationSummary();

    locked.current = true;
    dispatch({ type: 'submit' });
    const result = await submitClaim({
      profileId: status.profile_id,
      cycleId: status.cycle_id,
      reference: check.value,
    });

    if (result.ok) {
      dispatch({ type: 'success' });
      locked.current = false;
      onDone(copy.claim.submittedNotice);
      return;
    }

    // One database message covers "reference already used" and "claim already exists": check which.
    let key = result.key;
    if (key === 'duplicateReference') {
      let fresh: PaymentStatus | null = null;
      try {
        fresh = (await getMyStatus(status.profile_id)).payment_status;
      } catch {
        fresh = null;
      }
      key = resolveDuplicate(fresh);
    }

    dispatch({ type: 'fail', error: key });
    locked.current = false;
    if (key === 'alreadySubmitted') onDone(copy.claim.errors.alreadySubmitted);
  }

  return (
    <Card>
      <PaymentSection
        upi={upi.state}
        onRetry={upi.reload}
        amount={status.expected_amount}
        reference={status.payment_ref}
      />

      <div className="pay-card__claim">
        <p className="pay-card__question">{copy.claim.didYouPay}</p>

        {flow.step === 'idle' && (
          <button type="button" className="btn btn--primary btn--block" onClick={() => dispatch({ type: 'open' })}>
            {copy.claim.yesIPaid}
          </button>
        )}

        {flow.step !== 'idle' && (
          <form ref={validation.formRef} className="pay-card__form" onSubmit={(event) => void handleSubmit(event)} noValidate>
            {flow.error && <Notice tone="error">{copy.claim.errors[flow.error]}</Notice>}
            {/* Not required, but the most useful detail the Trust office can match when verifying: "Recommended".
                No maxLength on purpose: the browser would count spaces and letters of a pasted "1234 5678 9012" and cut
                it before digitsOnly12 sees it. digitsOnly12 keeps at most 12 digits. */}
            <div className="pay-card__utr">
              <TextField
                label={copy.claim.referenceLabel}
                badge={copy.claim.referenceBadge}
                hint={copy.claim.referenceHint}
                error={referenceError}
                type="text"
                inputMode="numeric"
                autoComplete="off"
                value={reference}
                disabled={flow.step === 'submitting'}
                onChange={(event) => {
                  setReference(digitsOnly12(event.target.value));
                  if (referenceError && validateUpiReference(digitsOnly12(event.target.value)).ok) {
                    setReferenceError(null);
                  }
                }}
              />
            </div>
            <FormValidationNotice visible={validation.showSummary} />
            <button type="submit" className="btn btn--primary btn--block" disabled={flow.step === 'submitting'}>
              {flow.step === 'submitting' ? copy.claim.submitting : copy.claim.submit}
            </button>
            <button
              type="button"
              className="btn btn--secondary btn--block"
              disabled={flow.step === 'submitting'}
              onClick={() => {
                setReferenceError(null);
                dispatch({ type: 'cancel' });
              }}
            >
              {copy.claim.cancel}
            </button>
          </form>
        )}
      </div>
    </Card>
  );
}
