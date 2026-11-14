import { describe, expect, it } from 'vitest';
import { buildUpiLink } from './upi';

const base = { upiId: 'trust@upi', payeeName: 'Example Trust', amount: 250, note: 'Monthly share' };

describe('buildUpiLink', () => {
  it('builds the upi://pay link with the expected parameters', () => {
    const link = buildUpiLink(base);
    expect(link.startsWith('upi://pay?')).toBe(true);
    const params = new URL(link).searchParams;
    expect(params.get('pa')).toBe('trust@upi');
    expect(params.get('pn')).toBe('Example Trust');
    expect(params.get('am')).toBe('250.00');
    expect(params.get('cu')).toBe('INR');
    expect(params.get('tn')).toBe('Monthly share');
  });

  it('always writes the amount with two decimals', () => {
    expect(new URL(buildUpiLink({ ...base, amount: 10 })).searchParams.get('am')).toBe('10.00');
    expect(new URL(buildUpiLink({ ...base, amount: 10.5 })).searchParams.get('am')).toBe('10.50');
    expect(new URL(buildUpiLink({ ...base, amount: 100000 })).searchParams.get('am')).toBe('100000.00');
  });

  it('encodes spaces as %20 and never as +', () => {
    const link = buildUpiLink(base);
    expect(link).toContain('pn=Example%20Trust');
    expect(link).toContain('tn=Monthly%20share');
    expect(link).not.toContain('+');
  });

  it('percent-encodes special characters in pn and tn', () => {
    const link = buildUpiLink({ ...base, payeeName: 'A & B, Trust', note: 'Year #1/2? a+b ₹' });
    expect(link).toContain('pn=A%20%26%20B%2C%20Trust');
    expect(link).toContain('%23'); // #
    expect(link).toContain('%2F'); // /
    expect(link).toContain('%3F'); // ?
    expect(link).toContain('a%2Bb'); // literal plus stays a plus after decoding
    expect(link).toContain('%E2%82%B9'); // ₹ as UTF-8
    expect(link).not.toContain('+');
  });

  it('round-trips pn and tn through URL parsing', () => {
    const payeeName = 'A & B, Trust (Ltd.)';
    const note = 'Year #1/2? a+b ₹ "quoted"';
    const params = new URL(buildUpiLink({ ...base, payeeName, note })).searchParams;
    expect(params.get('pn')).toBe(payeeName);
    expect(params.get('tn')).toBe(note);
  });

  it('encodes the @ in the UPI ID', () => {
    expect(buildUpiLink(base)).toContain('pa=trust%40upi');
  });

  it('omits tn when the note is empty', () => {
    expect(new URL(buildUpiLink({ ...base, note: '' })).searchParams.has('tn')).toBe(false);
    expect(new URL(buildUpiLink({ ...base, note: undefined })).searchParams.has('tn')).toBe(false);
    expect(new URL(buildUpiLink({ ...base, note: '   ' })).searchParams.has('tn')).toBe(false);
  });
});
