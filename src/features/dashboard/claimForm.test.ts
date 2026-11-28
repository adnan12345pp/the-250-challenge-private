import { describe, expect, it } from 'vitest';
import payCard from './PayCard.tsx?raw';
import textField from '../auth/TextField.tsx?raw';

// No DOM test setup in this project: the wiring of the UTR field is guarded by reading the source.
describe('claim form UTR field wiring', () => {
  it('stays optional: the field has a chip, a numeric keypad and a digit filter', () => {
    expect(payCard).toContain('badge={copy.claim.referenceBadge}');
    expect(payCard).toContain('inputMode="numeric"');
    // maxLength would cut a pasted "1234 5678 9012" (14 raw characters) before the filter sees it
    expect(payCard).not.toMatch(/maxLength=/);
    expect(payCard).toContain('setReference(digitsOnly12(event.target.value))');
    // submitting still goes through the existing 12-digit validation, which accepts an empty field
    expect(payCard).toContain('validateUpiReference(reference)');
  });

  it('has no upload, file or screenshot input', () => {
    expect(payCard).not.toMatch(/type="file"|accept=|capture=/);
  });

  it('TextField shows the chip beside the label and describes the input with it', () => {
    expect(textField).toContain('auth-field__label-row');
    expect(textField).toContain('auth-field__badge');
    expect(textField).toContain('badge ? badgeId : null');
  });
});
