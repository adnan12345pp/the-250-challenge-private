import jsQR from 'jsqr';
import { describe, expect, it } from 'vitest';
import { buildUpiLink, composeUpiNote } from './upi';
import {
  MIN_SAVED_QR_PIXELS,
  QUIET_ZONE_MODULES,
  makeQr,
  pngScaleFor,
  qrFileName,
  qrPixelSize,
  renderQrBitmap,
  type QrBitmap,
} from './qr';

describe('makeQr', () => {
  it('builds a square matrix whose size follows the QR version formula', () => {
    const qr = makeQr('upi://pay?pa=trust@upi&am=250.00');
    expect(qr.modules).toHaveLength(qr.size);
    for (const row of qr.modules) expect(row).toHaveLength(qr.size);
    expect(qr.size).toBe(21 + 4 * (qr.version - 1));
  });

  it('is deterministic and depends on the text', () => {
    const a = makeQr('upi://pay?pa=trust@upi&am=250.00');
    const b = makeQr('upi://pay?pa=trust@upi&am=250.00');
    const c = makeQr('upi://pay?pa=trust@upi&am=500.00');
    expect(a.modules).toEqual(b.modules);
    expect(a.modules).not.toEqual(c.modules);
  });

  it('has the three finder patterns (dark corners)', () => {
    const qr = makeQr('hello');
    const last = qr.size - 1;
    expect(qr.modules[0]?.[0]).toBe(true);
    expect(qr.modules[0]?.[last]).toBe(true);
    expect(qr.modules[last]?.[0]).toBe(true);
  });

  it('handles a full UPI link with encoded spaces and a rupee sign', () => {
    const link = buildUpiLink({
      upiId: 'trust@upi',
      payeeName: 'Al Athariya Educational Trust',
      amount: 1000,
      note: 'The 250 Challenge ₹',
    });
    expect(link).toContain('%20');
    expect(link).toContain('%E2%82%B9');
    const qr = makeQr(link);
    expect(qr.size).toBeGreaterThanOrEqual(21);
    expect(qr.size).toBeLessThanOrEqual(177);
  });
});

describe('qrPixelSize', () => {
  it('adds a 4-module quiet zone on each side', () => {
    const qr = makeQr('hello');
    expect(QUIET_ZONE_MODULES).toBe(4);
    expect(qrPixelSize(qr, 1)).toBe(qr.size + 8);
    expect(qrPixelSize(qr, 10)).toBe((qr.size + 8) * 10);
  });
});

function decode(bitmap: QrBitmap): string | null {
  return jsQR(bitmap.data, bitmap.width, bitmap.height)?.data ?? null;
}

const GUEST_LINK = buildUpiLink({
  upiId: 'trust@upi',
  payeeName: 'Al Athariya Educational Trust',
  amount: 250,
  note: composeUpiNote('The 250 Challenge'),
});

const REGISTERED_LINK = buildUpiLink({
  upiId: 'trust@upi',
  payeeName: 'Al Athariya Educational Trust',
  amount: 750,
  note: composeUpiNote('The 250 Challenge', 'K7M4XQ'),
});

describe('the QR encodes exactly the payload string', () => {
  it('decodes to the guest payload at a small scale', () => {
    expect(decode(renderQrBitmap(makeQr(GUEST_LINK), 6))).toBe(GUEST_LINK);
  });

  it('decodes to the registered payload, which carries the reference in tn', () => {
    const decoded = decode(renderQrBitmap(makeQr(REGISTERED_LINK), 6));
    expect(decoded).toBe(REGISTERED_LINK);
    const params = new URL(decoded ?? '').searchParams;
    expect(params.get('tn')).toBe('The 250 Challenge K7M4XQ');
    expect(params.get('am')).toBe('750.00');
    expect(params.get('pa')).toBe('trust@upi');
  });

  it('decodes the large saved size too', () => {
    const qr = makeQr(REGISTERED_LINK);
    expect(decode(renderQrBitmap(qr, pngScaleFor(qr, 1024)))).toBe(REGISTERED_LINK);
  });

  it('guest payload keeps the generic note and has no reference', () => {
    const params = new URL(decode(renderQrBitmap(makeQr(GUEST_LINK), 6)) ?? '').searchParams;
    expect(params.get('tn')).toBe('The 250 Challenge');
    expect(params.get('am')).toBe('250.00');
  });
});

describe('the saved QR image', () => {
  const payloads = [
    'upi://pay?pa=a@b',
    GUEST_LINK,
    REGISTERED_LINK,
    'upi://pay?' + 'x'.repeat(300),
  ];

  it('is at least 800 pixels on each side, for small and large codes', () => {
    expect(MIN_SAVED_QR_PIXELS).toBe(800);
    for (const payload of payloads) {
      const qr = makeQr(payload);
      const scale = pngScaleFor(qr, MIN_SAVED_QR_PIXELS);
      expect(qrPixelSize(qr, scale)).toBeGreaterThanOrEqual(800);
      expect(qrPixelSize(qr, pngScaleFor(qr, 1024))).toBeGreaterThanOrEqual(1024);
    }
  });

  it('is square with an opaque white background and a white quiet zone of at least 4 modules', () => {
    const qr = makeQr(REGISTERED_LINK);
    const scale = pngScaleFor(qr, MIN_SAVED_QR_PIXELS);
    const bitmap = renderQrBitmap(qr, scale);
    expect(bitmap.width).toBe(bitmap.height);
    expect(bitmap.width).toBe(qrPixelSize(qr, scale));
    expect(bitmap.data).toHaveLength(bitmap.width * bitmap.height * 4);

    const margin = QUIET_ZONE_MODULES * scale;
    let quietZoneNotWhite = 0;
    let notPureOrOpaque = 0;
    let black = 0;
    for (let y = 0; y < bitmap.height; y++) {
      for (let x = 0; x < bitmap.width; x++) {
        const o = (y * bitmap.width + x) * 4;
        const r = bitmap.data[o];
        const white = r === 255 && bitmap.data[o + 1] === 255 && bitmap.data[o + 2] === 255 && bitmap.data[o + 3] === 255;
        const inQuietZone = x < margin || y < margin || x >= bitmap.width - margin || y >= bitmap.height - margin;
        if (inQuietZone && !white) quietZoneNotWhite++;
        if (!white && !(r === 0 && bitmap.data[o + 1] === 0 && bitmap.data[o + 2] === 0 && bitmap.data[o + 3] === 255)) {
          notPureOrOpaque++;
        }
        if (r === 0) black++;
      }
    }
    expect(quietZoneNotWhite).toBe(0);
    expect(notPureOrOpaque).toBe(0); // every pixel is opaque pure black or pure white
    expect(black).toBeGreaterThan(0);
  });

  it('puts the amount, and for registered users the reference, in the file name', () => {
    expect(qrFileName(750, 'K7M4XQ')).toBe('250-challenge-750-K7M4XQ.png');
    expect(qrFileName(250)).toBe('250-challenge-250.png');
    expect(qrFileName(250, null)).toBe('250-challenge-250.png');
    expect(qrFileName(250, '  ')).toBe('250-challenge-250.png');
  });
});
