import { useEffect, useMemo, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { copyText } from '../../lib/clipboard';
import { formatNumber } from '../../lib/format';
import { makeQr, qrFileName, qrToPngBlob } from '../../lib/qr';
import { qrShareAvailable, shareQrFile } from '../../lib/shareQr';
import { buildUpiLink, composeUpiNote } from '../../lib/upi';
import { QrCanvas } from './QrCanvas';
import './payments.css';

interface PaymentPanelProps {
  upiId: string;
  // rupees; null = no valid amount yet (no QR is drawn)
  amount: number | null;
  // Payment reference of a registered profile. It goes into the QR note (tn) and the saved file name only; the donor
  // is not shown it. Never set for guests. It is a hint for the Trust office, not proof of payment.
  reference?: string | null;
}

type Feedback = 'idle' | 'copied' | 'copyFailed' | 'saveFailed' | 'shareFailed';

// QR-first payment panel shared by the guest screen and the monthly pay flow.
// There is no link button: tapping a upi:// link is rejected by GPay, Supermoney and BHIM,
// while the same payload scanned as a QR works. Nothing is stored or sent anywhere: the QR is generated
// in the browser.
// On touch devices that can share image files, "Share QR" hands the picture to the phone's share sheet (the donor picks
// their UPI app there). "Save QR image" stays as the second way (save, then scan from the gallery); elsewhere it is the
// only one.
export function PaymentPanel({ upiId, amount, reference = null }: PaymentPanelProps) {
  const [feedback, setFeedback] = useState<Feedback>('idle');
  // decided once, synchronously, like the loading placeholder (PaymentSection) so the two have the same layout
  const [canShare] = useState(qrShareAvailable);
  // the picture to share, built ahead of the tap: navigator.share must be called straight from the click
  const [shareFile, setShareFile] = useState<File | null>(null);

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

  // Build the share File whenever the QR changes (same PNG and file name as Save QR image, reference included).
  useEffect(() => {
    setShareFile(null);
    if (!canShare || !qr || amount === null) return undefined;
    let active = true;
    void qrToPngBlob(qr).then((blob) => {
      if (active && blob) setShareFile(new File([blob], qrFileName(amount, reference), { type: 'image/png' }));
    });
    return () => {
      active = false;
    };
  }, [canShare, qr, amount, reference]);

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

  // Called straight from the click: shareQrFile calls navigator.share before anything asynchronous. Closing the share
  // sheet is silent; any other failure points the donor to Save QR image.
  function handleShare() {
    if (!shareFile) return;
    void shareQrFile(navigator, shareFile).then((outcome) => {
      if (outcome === 'failed') setFeedback('shareFailed');
    });
  }

  const amountText = amount === null ? '' : formatNumber(amount);
  const hasQr = qr !== null && amount !== null;

  return (
    <div className={canShare ? 'payment-panel payment-panel--share' : 'payment-panel'}>
      {/* The amount line, the tile and the buttons are always rendered, so nothing jumps
          when an amount is chosen. */}
      <p className="payment-panel__amount" aria-hidden={hasQr ? undefined : true}>
        {/* a non-breaking space, not ' ': a plain space collapses to a zero-height line and the panel would be shorter than its loading placeholder */}
        {hasQr ? fill(copy.payment.amountLine, { amount: amountText }) : '\u00A0'}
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

      {/* Phone-sized screens: the steps text and the buttons come first. Larger screens: scan from the screen. */}
      <p className="payment-panel__hint payment-panel__only-phone">
        {canShare ? copy.payment.stepsPhoneShare : copy.payment.stepsPhone}
      </p>
      <p className="payment-panel__hint payment-panel__only-desktop">{copy.payment.scanDesktop}</p>

      {canShare && (
        <button
          type="button"
          className="btn btn--primary payment-panel__share"
          disabled={!hasQr || shareFile === null}
          onClick={handleShare}
        >
          {copy.payment.shareQr}
        </button>
      )}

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

      <p className="payment-panel__feedback" role="status">
        {feedback === 'copied' && copy.payment.copied}
        {feedback === 'copyFailed' && copy.payment.copyFailed}
        {feedback === 'saveFailed' && copy.payment.saveFailed}
        {feedback === 'shareFailed' && copy.payment.shareFailed}
      </p>

      <p className="payment-panel__hint">{copy.payment.tryAnotherApp}</p>
    </div>
  );
}
