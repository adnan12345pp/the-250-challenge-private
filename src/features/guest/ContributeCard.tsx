import { useId, useState } from 'react';
import { Card } from '../../components/ui/Card';
import { copy, fill } from '../../content/copy';
import { MAX_AMOUNT, MIN_AMOUNT, QUICK_AMOUNTS, parseAmount, type AmountError } from '../../lib/amount';
import { formatNumber } from '../../lib/format';
import { buildUpiLink } from '../../lib/upi';
import type { GuestUpiInfo } from './api';
import type { RemoteState } from './hooks';
import { UpiFallback } from './UpiFallback';

interface ContributeCardProps {
  upi: RemoteState<GuestUpiInfo>;
  onRetryUpi: () => void;
}

function amountMessage(reason: AmountError): string | null {
  const values = { min: formatNumber(MIN_AMOUNT), maxAmount: formatNumber(MAX_AMOUNT) };
  switch (reason) {
    case 'not_whole':
      return copy.amount.notWhole;
    case 'too_low':
      return fill(copy.amount.tooLow, values);
    case 'too_high':
      return fill(copy.amount.tooHigh, values);
    case 'empty':
      return null;
  }
}

export function ContributeCard({ upi, onRetryUpi }: ContributeCardProps) {
  // The amount lives in React state only; nothing is stored.
  const [amountText, setAmountText] = useState('');
  const [tapped, setTapped] = useState(false);

  const ids = useId();
  const titleId = `${ids}-title`;
  const quickId = `${ids}-quick`;
  const inputId = `${ids}-amount`;
  const hintId = `${ids}-hint`;
  const errorId = `${ids}-error`;

  const parsed = parseAmount(amountText);
  const message = parsed.ok ? null : amountMessage(parsed.reason);
  const selectedQuick = parsed.ok ? parsed.rupees : null;
  const canPay = parsed.ok && upi.status === 'ready';

  // Synchronous on purpose: no await before the navigation, so the browser still treats it as
  // part of the tap. The button stays disabled until the UPI details are loaded.
  function handlePay() {
    if (!parsed.ok || upi.status !== 'ready') return;
    const link = buildUpiLink({
      upiId: upi.data.upi_id,
      payeeName: copy.upi.payeeName,
      amount: parsed.rupees,
      note: copy.upi.note,
    });
    setTapped(true);
    window.location.href = link;
  }

  return (
    <Card aria-labelledby={titleId}>
      <h2 id={titleId} className="card__title">
        {copy.guest.title}
      </h2>
      <p className="guest__intro">{copy.guest.intro}</p>

      <p id={quickId} className="field-label">
        {copy.guest.quickLabel}
      </p>
      <div className="amount-chips" role="radiogroup" aria-labelledby={quickId}>
        {QUICK_AMOUNTS.map((value) => (
          <label key={value} className="chip">
            <input
              className="chip__input visually-hidden"
              type="radio"
              name={`${ids}-quick-amount`}
              value={value}
              checked={selectedQuick === value}
              onChange={() => setAmountText(String(value))}
            />
            <span className="chip__label">₹{value}</span>
          </label>
        ))}
      </div>

      <label htmlFor={inputId} className="field-label">
        {copy.guest.customLabel}
      </label>
      <div className="amount-field">
        <span className="amount-field__prefix" aria-hidden="true">
          ₹
        </span>
        <input
          id={inputId}
          className="amount-field__input"
          type="text"
          inputMode="numeric"
          pattern="[0-9]*"
          autoComplete="off"
          value={amountText}
          onChange={(event) => setAmountText(event.target.value)}
          aria-invalid={message !== null}
          aria-describedby={message ? `${hintId} ${errorId}` : hintId}
        />
      </div>
      <p id={hintId} className="field-hint">
        {fill(copy.guest.customHint, { min: formatNumber(MIN_AMOUNT), maxAmount: formatNumber(MAX_AMOUNT) })}
      </p>
      <p id={errorId} className="field-error" aria-live="polite">
        {message}
      </p>

      <button type="button" className="btn btn--primary btn--block" disabled={!canPay} onClick={handlePay}>
        {copy.guest.button}
      </button>

      {tapped && (
        <p className="guest__note" role="status">
          {copy.guest.afterTap}
        </p>
      )}

      <UpiFallback upi={upi} onRetry={onRetryUpi} />
    </Card>
  );
}
