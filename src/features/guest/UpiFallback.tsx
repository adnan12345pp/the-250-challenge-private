import { useEffect, useState } from 'react';
import { ErrorState } from '../../components/ui/ErrorState';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { copyText } from '../../lib/clipboard';
import type { GuestUpiInfo } from './api';
import type { RemoteState } from './hooks';

interface UpiFallbackProps {
  upi: RemoteState<GuestUpiInfo>;
  onRetry: () => void;
}

type CopyState = 'idle' | 'copied' | 'failed';

// Always shown under the contribute button: desktop browsers cannot open upi:// links.
export function UpiFallback({ upi, onRetry }: UpiFallbackProps) {
  const [copyState, setCopyState] = useState<CopyState>('idle');

  useEffect(() => {
    if (copyState === 'idle') return;
    const id = window.setTimeout(() => setCopyState('idle'), 2500);
    return () => window.clearTimeout(id);
  }, [copyState]);

  async function handleCopy(upiId: string) {
    setCopyState((await copyText(upiId)) ? 'copied' : 'failed');
  }

  return (
    <div className="upi-fallback" aria-busy={upi.status === 'loading'}>
      <p className="upi-fallback__title">{copy.fallback.title}</p>

      {upi.status === 'loading' && (
        <div className="upi-fallback__body">
          <span className="visually-hidden" role="status">
            {copy.states.loading}
          </span>
          <Skeleton variant="qr" />
          <Skeleton variant="line" />
        </div>
      )}

      {upi.status === 'error' && <ErrorState message={copy.states.upiError} onRetry={onRetry} />}

      {upi.status === 'ready' && (
        <div className="upi-fallback__body">
          <img
            className="upi-fallback__qr"
            src={upi.data.upi_qr_url}
            alt={copy.fallback.qrAlt}
            referrerPolicy="no-referrer"
            decoding="async"
          />
          <div className="upi-fallback__id-row">
            <span className="upi-fallback__id-label">{copy.fallback.upiIdLabel}</span>
            <code className="upi-fallback__id">{upi.data.upi_id}</code>
            <button type="button" className="btn btn--secondary" onClick={() => void handleCopy(upi.data.upi_id)}>
              {copy.fallback.copy}
            </button>
          </div>
          <p className="upi-fallback__copy-status" role="status">
            {copyState === 'copied' && copy.fallback.copied}
            {copyState === 'failed' && copy.fallback.copyFailed}
          </p>
        </div>
      )}
    </div>
  );
}
