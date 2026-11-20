import { useEffect, useRef } from 'react';
import { drawQr, type QrMatrix } from '../../lib/qr';
import './payments.css';

// Drawn at about twice the displayed size (see --qr-size) so it stays sharp on dense screens.
const TARGET_PIXELS = 352;

export function QrCanvas({ qr, label }: { qr: QrMatrix; label: string }) {
  const ref = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    const canvas = ref.current;
    if (!canvas) return;
    drawQr(canvas, qr, Math.max(1, Math.ceil(TARGET_PIXELS / (qr.size + 8))));
  }, [qr]);

  return (
    <div className="qr-tile">
      <canvas ref={ref} className="qr-canvas" role="img" aria-label={label} />
    </div>
  );
}
