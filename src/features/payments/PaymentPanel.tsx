import { useEffect, useMemo, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { copyText } from '../../lib/clipboard';
import { formatNumber } from '../../lib/format';
import { makeQr, qrFileName, qrToPngBlob } from '../../lib/qr';
import { buildUpiLink, composeUpiNote } from '../../lib/upi';
import { QrCanvas } from './QrCanvas';
import './payments.css';

interface PaymentPanelProps {
  upiId: string;
  // rupees; null = no valid amount yet (no QR is drawn)
  amount: number | null;
  // Payment reference of a registered profile. Goes into the UPI note and the QR. Never set for guests.
  // It is a hint for the Trust office, not proof of payment.
  reference?: string | null;
}

type Feedback = 'idle' | 'copied' | 'copyFailed' | 'saveFailed';

// QR-first payment panel shared by the guest screen and the monthly pay flow.
// There is no link button: tapping a upi:// link is rejected by GPay, Supermoney and BHIM,
// while the same payload scanned as a QR works. Nothing is stored or sent anywhere: the QR is generated
// in the browser.
export function PaymentPanel({ upiId, amount, reference = null }: PaymentPanelProps) {
  const [feedback, setFeedback] = useState<Feedback>('idle');

  // The QR payload (the upi://pay string). Keeps the amount (am) and the note (tn).
  const payload = useMemo(
    () =>
      amount === null
        ? null
        : buildUpiLink({
            upiId,
            payeeName: copy.upi.payeeName,
            amount,
            note: composeUpiNote(copy.upi.note, reference),
          }),
    [upiId, amount, reference],
  );
  const qr = useMemo(() => (payload ? makeQr(payload) : null), [payload]);

  useEffect(() => {
    if (feedback === 'idle') return;
    const id = window.setTimeout(() => setFeedback('idle'), 2500);
    return () => window.clearTimeout(id);
  }, [feedback]);

  async function handleCopy(text: string) {
    setFeedback((await copyText(text)) ? 'copied' : 'copyFailed');
  }

  async function handleSave() {
    if (!qr || amount === null) return;
    const blob = await qrToPngBlob(qr);
    if (!blob) {
      setFeedback('saveFailed');
      return;
    }
    // Note: on iOS a blob download goes to the Files app, not to Photos. Not handled yet.
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = qrFileName(amount, reference);
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  const amountText = amount === null ? '' : formatNumber(amount);
  const hasQr = qr !== null && amount !== null;

  return (
    <div className="payment-panel">
      {/* The amount line, the tile and the Save button are always rendered, so nothing jumps
          when an amount is chosen. */}
      <p className="payment-panel__amount" aria-hidden={hasQr ? undefined : true}>
        {hasQr ? fill(copy.payment.amountLine, { amount: amountText }) : ' '}
      </p>
      {hasQr ? (
        <QrCanvas qr={qr} label={fill(copy.payment.qrAlt, { amount: amountText })} />
      ) : (
        <div className="qr-tile">
          <p className="qr-placeholder" role="status">
            {copy.payment.enterAmount}
          </p>
        </div>
      )}

      {/* Phone-sized screens: Save QR is the main action. Larger screens: scan from the screen. */}
      <p className="payment-panel__hint payment-panel__only-phone">{copy.payment.stepsPhone}</p>
      <p className="payment-panel__hint payment-panel__only-desktop">{copy.payment.scanDesktop}</p>

      <button
        type="button"
        className="btn btn--secondary payment-panel__save"
        disabled={!hasQr}
        onClick={() => void handleSave()}
      >
        {copy.payment.saveQr}
      </button>

      <p className="payment-panel__hint">{copy.payment.upiIdOption}</p>
      <div className="payment-panel__id-row">
        <span className="payment-panel__id-label">{copy.payment.upiIdLabel}</span>
        <code className="payment-panel__id">{upiId}</code>
        <button type="button" className="btn btn--secondary" onClick={() => void handleCopy(upiId)}>
          {copy.payment.copy}
        </button>
      </div>

      {reference && (
        <>
          <div className="payment-panel__id-row">
            <span className="payment-panel__id-label">{copy.payment.referenceLabel}</span>
            <code className="payment-panel__id">{reference}</code>
            <button type="button" className="btn btn--secondary" onClick={() => void handleCopy(reference)}>
              {copy.payment.copy}
            </button>
          </div>
          <p className="payment-panel__hint">{copy.payment.referenceHint}</p>
        </>
      )}

      <p className="payment-panel__feedback" role="status">
        {feedback === 'copied' && copy.payment.copied}
        {feedback === 'copyFailed' && copy.payment.copyFailed}
        {feedback === 'saveFailed' && copy.payment.saveFailed}
      </p>

      <p className="payment-panel__hint">{copy.payment.tryAnotherApp}</p>
    </div>
  );
}
