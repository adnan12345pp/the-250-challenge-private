import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import panelSource from './PaymentPanel.tsx?raw';
import sectionSource from './PaymentSection.tsx?raw';

// The donor is not shown the payment reference: the UPI ID is the only thing to copy. The reference stays in the QR
// note (tn) and the admin view.
describe('donor payment panel', () => {
  it('has no copy for a visible payment reference', () => {
    const keys = Object.keys(copy.payment);
    expect(keys).not.toContain('referenceLabel');
    expect(keys).not.toContain('referenceHint');
  });

  it('renders only the UPI ID as a copyable value, in the panel and in its skeleton', () => {
    expect(panelSource.match(/handleCopy\(/g)?.length).toBe(2); // the definition and the one UPI ID button
    expect(panelSource).toContain('handleCopy(upiId)');
    expect(panelSource).not.toMatch(/\{reference\}/);
    expect(panelSource).not.toContain('payment.reference');
    expect(sectionSource).not.toContain('payment.reference');
    expect(sectionSource).not.toContain('hasReference');
  });

  it('still puts the reference into the QR note and the saved file name', () => {
    expect(panelSource).toContain('composeUpiNote(copy.upi.note, reference)');
    expect(panelSource).toContain('qrFileName(amount, reference)');
  });
});

describe('claim form UPI transaction ID', () => {
  it('keeps the prominent label and shows a "Recommended" chip instead of "Optional"', () => {
    expect(copy.claim.referenceLabel).toBe('UPI transaction ID (12 digits)');
    expect(copy.claim.referenceBadge).toBe('Recommended');
    expect(copy.claim.referenceHint).not.toMatch(/optional/i);
  });

  it('names the number the way each UPI app does, in one short hint', () => {
    const hint = copy.claim.referenceHint;
    expect(hint).toContain('GPay “UPI transaction ID”');
    expect(hint).toContain('PhonePe “UTR”');
    expect(hint).toContain('Paytm “UPI Ref No”');
    expect(hint).toContain('others “UPI Reference ID”');
    expect(hint.length).toBeLessThan(150);
  });

  it('asks for no screenshot or upload', () => {
    expect(copy.claim.referenceHint).not.toMatch(/screenshot|upload|photo|image/i);
  });
});
