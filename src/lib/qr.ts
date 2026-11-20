// QR codes are generated in the browser (nothing is sent to any service).
// Error correction level M, quiet zone of 4 modules, black on white regardless of theme.
import { encode } from 'uqr';

export const QUIET_ZONE_MODULES = 4;
// The saved image is scanned from the phone gallery, so it is never smaller than this.
export const MIN_SAVED_QR_PIXELS = 800;
const DEFAULT_SAVED_QR_PIXELS = 1024;

export interface QrMatrix {
  version: number;
  size: number; // modules per side, without the quiet zone
  modules: boolean[][]; // true = black
}

export function makeQr(text: string): QrMatrix {
  const result = encode(text, { ecc: 'M', border: 0 });
  return { version: result.version, size: result.size, modules: result.data };
}

// Pixels per side for a given scale (pixels per module), quiet zone included.
export function qrPixelSize(qr: QrMatrix, scale: number): number {
  return (qr.size + QUIET_ZONE_MODULES * 2) * scale;
}

// Pixels per module needed so the image is at least minPixels per side.
export function pngScaleFor(qr: QrMatrix, minPixels: number): number {
  return Math.max(1, Math.ceil(minPixels / (qr.size + QUIET_ZONE_MODULES * 2)));
}

export interface QrBitmap {
  width: number;
  height: number;
  data: Uint8ClampedArray<ArrayBuffer>; // RGBA, row by row
}

// The QR as plain pixels: opaque white background, black modules, quiet zone around them.
// drawQr and the saved PNG draw the same picture; this form exists so it can be tested without a canvas.
export function renderQrBitmap(qr: QrMatrix, scale: number): QrBitmap {
  const total = qrPixelSize(qr, scale);
  const data = new Uint8ClampedArray(new ArrayBuffer(total * total * 4)).fill(255); // white, alpha 255
  for (let my = 0; my < qr.size; my++) {
    const row = qr.modules[my];
    if (!row) continue;
    for (let mx = 0; mx < qr.size; mx++) {
      if (!row[mx]) continue;
      for (let dy = 0; dy < scale; dy++) {
        const py = (my + QUIET_ZONE_MODULES) * scale + dy;
        for (let dx = 0; dx < scale; dx++) {
          const offset = (py * total + (mx + QUIET_ZONE_MODULES) * scale + dx) * 4;
          data[offset] = 0;
          data[offset + 1] = 0;
          data[offset + 2] = 0;
        }
      }
    }
  }
  return { width: total, height: total, data };
}

export function drawQr(canvas: HTMLCanvasElement, qr: QrMatrix, scale: number): void {
  const bitmap = renderQrBitmap(qr, scale);
  canvas.width = bitmap.width;
  canvas.height = bitmap.height;
  const context = canvas.getContext('2d');
  if (!context) return;
  context.putImageData(new ImageData(bitmap.data, bitmap.width, bitmap.height), 0, 0);
}

// A large PNG for saving and scanning from the gallery (at least MIN_SAVED_QR_PIXELS per side).
export function qrToPngBlob(qr: QrMatrix, minPixels = DEFAULT_SAVED_QR_PIXELS): Promise<Blob | null> {
  const scale = pngScaleFor(qr, Math.max(minPixels, MIN_SAVED_QR_PIXELS));
  const canvas = document.createElement('canvas');
  drawQr(canvas, qr, scale);
  return new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
}

// File name of the saved QR: 250-challenge-750.png, or 250-challenge-750-K7M4XQ.png with a payment reference.
export function qrFileName(amount: number, reference?: string | null): string {
  const ref = reference?.trim();
  return ref ? `250-challenge-${amount}-${ref}.png` : `250-challenge-${amount}.png`;
}
