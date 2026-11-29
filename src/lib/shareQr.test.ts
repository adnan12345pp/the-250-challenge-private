import { describe, expect, it, vi } from 'vitest';
import {
  canShareQrFiles,
  isFileShareSupported,
  isTouchDevice,
  qrShareAvailable,
  qrSharePayload,
  shareQrFile,
  type ShareCapableNavigator,
} from './shareQr';

const file = () => new File([new Uint8Array([1, 2, 3])], '250-challenge-750-K7M4XQ.png', { type: 'image/png' });
const touch = (matches: boolean) => () => ({ matches });

describe('isFileShareSupported', () => {
  it('is true when canShare accepts an image file, and asks with { files } only', () => {
    const canShare = vi.fn((_data?: ShareData) => true);
    expect(isFileShareSupported({ canShare, share: async () => undefined })).toBe(true);
    expect(canShare).toHaveBeenCalledTimes(1);
    const arg = canShare.mock.calls[0]?.[0] as { files?: File[] } & Record<string, unknown>;
    expect(Object.keys(arg)).toEqual(['files']);
    expect(arg.files?.[0]?.type).toBe('image/png');
  });

  it('is false when files cannot be shared, or the API is missing or throws', () => {
    expect(isFileShareSupported({ canShare: () => false, share: async () => undefined })).toBe(false);
    expect(isFileShareSupported({ share: async () => undefined })).toBe(false); // no canShare
    expect(isFileShareSupported({ canShare: () => true })).toBe(false); // no share
    expect(
      isFileShareSupported({
        canShare: () => {
          throw new Error('nope');
        },
        share: async () => undefined,
      }),
    ).toBe(false);
    expect(isFileShareSupported({})).toBe(false);
    expect(isFileShareSupported(undefined)).toBe(false);
    expect(isFileShareSupported(null)).toBe(false);
  });
});

describe('isTouchDevice and canShareQrFiles (touch devices only)', () => {
  const capable: ShareCapableNavigator = { canShare: () => true, share: async () => undefined };

  it('reads (pointer: coarse)', () => {
    const query = vi.fn((_query: string) => ({ matches: true }));
    expect(isTouchDevice(query)).toBe(true);
    expect(query).toHaveBeenCalledWith('(pointer: coarse)');
    expect(isTouchDevice(touch(false))).toBe(false);
    expect(isTouchDevice(undefined)).toBe(false);
    expect(
      isTouchDevice(() => {
        throw new Error('x');
      }),
    ).toBe(false);
  });

  it('needs BOTH a coarse pointer and file sharing: a desktop that can share files still gets Save only', () => {
    expect(canShareQrFiles(capable, touch(true))).toBe(true);
    expect(canShareQrFiles(capable, touch(false))).toBe(false);
    expect(canShareQrFiles({ canShare: () => false, share: async () => undefined }, touch(true))).toBe(false);
    expect(canShareQrFiles({}, touch(true))).toBe(false);
  });

  it('is false outside a browser (no navigator or window), so the node test environment and server code are safe', () => {
    expect(qrShareAvailable()).toBe(false);
  });
});

describe('qrSharePayload', () => {
  it('has exactly the key files: no text, url or title', () => {
    const f = file();
    const payload = qrSharePayload(f);
    expect(Object.keys(payload)).toEqual(['files']);
    expect(payload.files).toEqual([f]);
    expect(payload).not.toHaveProperty('text');
    expect(payload).not.toHaveProperty('url');
    expect(payload).not.toHaveProperty('title');
  });
});

describe('shareQrFile', () => {
  it('calls navigator.share synchronously (from the tap), once, with the file only', async () => {
    const share = vi.fn(async (_data?: ShareData) => undefined);
    const f = file();
    const result = shareQrFile({ share }, f); // NOT awaited yet
    expect(share).toHaveBeenCalledTimes(1); // already called: no await before it
    const arg = share.mock.calls[0]?.[0] as Record<string, unknown>;
    expect(Object.keys(arg)).toEqual(['files']);
    expect((arg.files as File[])[0]).toBe(f);
    expect(await result).toBe('shared');
  });

  it('closing the share sheet (AbortError) is cancelled, not an error', async () => {
    const abort = Object.assign(new Error('Share canceled'), { name: 'AbortError' });
    expect(await shareQrFile({ share: async () => Promise.reject(abort) }, file())).toBe('cancelled');
    expect(await shareQrFile({ share: async () => Promise.reject(new DOMException('x', 'AbortError')) }, file())).toBe('cancelled');
  });

  it('other failures are reported as failed', async () => {
    expect(
      await shareQrFile({ share: async () => Promise.reject(Object.assign(new Error('x'), { name: 'NotAllowedError' })) }, file()),
    ).toBe('failed');
    expect(await shareQrFile({ share: async () => Promise.reject('plain string') }, file())).toBe('failed');
  });

  it('a synchronous throw and a missing share are handled (never throws)', async () => {
    expect(
      await shareQrFile(
        {
          share: () => {
            throw new Error('boom');
          },
        },
        file(),
      ),
    ).toBe('failed');
    expect(
      await shareQrFile(
        {
          share: () => {
            throw Object.assign(new Error('x'), { name: 'AbortError' });
          },
        },
        file(),
      ),
    ).toBe('cancelled');
    expect(await shareQrFile({}, file())).toBe('failed');
  });
});
