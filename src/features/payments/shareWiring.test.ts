import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import guestCard from '../guest/ContributeCard.tsx?raw';
import payCard from '../dashboard/PayCard.tsx?raw';
import panelSource from './PaymentPanel.tsx?raw';
import sectionSource from './PaymentSection.tsx?raw';

// No DOM test setup in this project: the wiring is guarded by reading the source. The behaviour of the helper itself
// (payload, AbortError, support detection) is tested in src/lib/shareQr.test.ts.
describe('Share QR on the guest and donor payment panels', () => {
  it('both screens use the one shared panel, so both get the button', () => {
    expect(guestCard).toContain('PaymentSection');
    expect(payCard).toContain('PaymentSection');
  });

  it('offers Share QR only when touch + file sharing are supported, decided once and synchronously', () => {
    expect(panelSource).toContain('useState(qrShareAvailable)');
    expect(panelSource).toContain('{canShare && (');
    expect(panelSource).toContain('copy.payment.shareQr');
  });

  it('keeps Save QR image visible in every case as its own button', () => {
    expect(panelSource).toContain('copy.payment.saveQr');
    expect(panelSource).toContain('onClick={() => void handleSave()}');
    expect(panelSource).not.toMatch(/canShare\s*\?[^:]*saveQr/); // Save is never swapped out for Share
  });

  it('pre-builds the File (same PNG and file name as Save) and calls share straight from the click', () => {
    expect(panelSource).toContain('setShareFile(new File([blob], qrFileName(amount, reference), { type: \'image/png\' }))');
    expect(panelSource).toContain('disabled={!hasQr || shareFile === null}');
    // the handler is not async and does not await anything before sharing
    expect(panelSource).toContain('function handleShare() {');
    expect(panelSource).toContain('void shareQrFile(navigator, shareFile)');
    expect(panelSource).not.toMatch(/async function handleShare/);
  });

  it('shows a message only when sharing really failed (closing the sheet is silent)', () => {
    expect(panelSource).toContain("if (outcome === 'failed') setFeedback('shareFailed')");
    expect(panelSource).not.toContain("'cancelled'");
  });

  it('never builds a upi:// link or a Pay now button', () => {
    for (const source of [panelSource, sectionSource]) {
      expect(source).not.toMatch(/href=\{?['"`]?upi:/i);
      expect(source).not.toMatch(/Pay now|Open UPI|window\.open|location\.href/i);
    }
    for (const text of Object.values(copy.payment)) {
      expect(text).not.toMatch(/Pay now|Open UPI app/i);
    }
  });

  it('the loading placeholder makes the same decision, so it has the same buttons and hint', () => {
    expect(sectionSource).toContain('const canShare = qrShareAvailable();');
    expect(sectionSource).toContain("canShare ? 'payment-panel payment-panel--share' : 'payment-panel'");
    expect(sectionSource).toContain('{canShare && <Skeleton variant="control" />}');
    expect(sectionSource).toContain('canShare ? copy.payment.stepsPhoneShare : copy.payment.stepsPhone');
  });

  it('has plain copy for the share button, its hint and its failure', () => {
    expect(copy.payment.shareQr).toBe('Share QR');
    expect(copy.payment.stepsPhoneShare).toBe('Share the QR or save it, then scan it from your gallery in your UPI app.');
    expect(copy.payment.shareFailed).toBe('Could not share the image. Use Save QR image instead.');
    expect(copy.payment.shareFailed).toContain('Save QR image'); // names the other way
  });
});

describe('the "try another UPI app" sentence is gone', () => {
  it('is in neither the panel, its loading placeholder nor copy.ts', () => {
    for (const source of [panelSource, sectionSource]) expect(source).not.toContain('tryAnotherApp');
    expect(Object.keys(copy.payment)).not.toContain('tryAnotherApp');
    expect(JSON.stringify(copy.payment)).not.toMatch(/does not go through|try another UPI app/i);
  });
});
