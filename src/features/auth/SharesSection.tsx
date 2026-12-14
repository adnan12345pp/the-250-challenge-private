import { useId } from 'react';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { monthlyAmount } from './validation';

interface SharesSectionProps {
  shares: number;
  onShares: (value: number) => void;
  remaining: number;
  accepted: boolean;
  onAccepted: (value: boolean) => void;
  sharesError?: string | null;
  acceptedError?: string | null;
}

// Shares stepper (1 to remaining), the computed monthly amount and the required commitment checkbox.
export function SharesSection({
  shares,
  onShares,
  remaining,
  accepted,
  onAccepted,
  sharesError,
  acceptedError,
}: SharesSectionProps) {
  const ids = useId();
  const amount = formatNumber(monthlyAmount(shares));

  return (
    <div className="auth-shares">
      <p id={`${ids}-label`} className="auth-field__label">
        {copy.auth.signup.sharesLabel}
      </p>
      <div
        className="auth-stepper"
        role="group"
        aria-labelledby={`${ids}-label`}
        aria-invalid={sharesError ? true : undefined}
        tabIndex={sharesError ? -1 : undefined}
      >
        <button
          type="button"
          className="btn btn--secondary auth-stepper__button"
          aria-label={copy.auth.signup.decreaseShares}
          disabled={shares <= 1}
          onClick={() => onShares(shares - 1)}
        >
          −
        </button>
        <output className="auth-stepper__value" aria-live="polite">
          {shares}
        </output>
        <button
          type="button"
          className="btn btn--secondary auth-stepper__button"
          aria-label={copy.auth.signup.increaseShares}
          disabled={shares >= remaining}
          onClick={() => onShares(shares + 1)}
        >
          +
        </button>
      </div>
      <p className="auth-field__hint">{fill(copy.auth.signup.sharesHint, { max: formatNumber(remaining) })}</p>
      <p className="auth-field__error" aria-live="polite">
        {sharesError}
      </p>

      <p className="auth-amount">{fill(copy.auth.signup.amountLabel, { amount })}</p>

      <label className="auth-check">
        <input
          type="checkbox"
          checked={accepted}
          aria-invalid={acceptedError ? true : undefined}
          onChange={(event) => onAccepted(event.target.checked)}
        />
        <span>{fill(copy.auth.signup.commitment, { amount })}</span>
      </label>
      <p className="auth-field__error" aria-live="polite">
        {acceptedError}
      </p>
    </div>
  );
}
