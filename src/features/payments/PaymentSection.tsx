import { ErrorState } from '../../components/ui/ErrorState';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import type { GuestUpiInfo } from '../guest/api';
import type { RemoteState } from '../guest/hooks';
import { PaymentPanel } from './PaymentPanel';
import './payments.css';

interface PaymentSectionProps {
  upi: RemoteState<GuestUpiInfo>;
  onRetry: () => void;
  amount: number | null;
  // registered users only (see PaymentPanel)
  reference?: string | null;
}

// Loading placeholder with the same structure as PaymentPanel, so nothing moves when the UPI details
// arrive. The hint texts are the real strings, hidden, so they wrap and take the same height.
function PaymentSkeleton({ hasReference }: { hasReference: boolean }) {
  return (
    <div className="payment-panel" aria-busy="true">
      <span className="visually-hidden" role="status">
        {copy.states.loading}
      </span>
      <p className="payment-panel__amount payment-panel__ghost" aria-hidden="true">
        &nbsp;
      </p>
      <div className="qr-tile">
        <Skeleton variant="qr" />
      </div>
      <p className="payment-panel__hint payment-panel__ghost payment-panel__only-phone" aria-hidden="true">
        {copy.payment.stepsPhone}
      </p>
      <p className="payment-panel__hint payment-panel__ghost payment-panel__only-desktop" aria-hidden="true">
        {copy.payment.scanDesktop}
      </p>
      <Skeleton variant="control" />
      <p className="payment-panel__hint payment-panel__ghost" aria-hidden="true">
        {copy.payment.upiIdOption}
      </p>
      <div className="payment-panel__id-row">
        <Skeleton variant="control" />
      </div>
      {hasReference && (
        <>
          <div className="payment-panel__id-row">
            <Skeleton variant="control" />
          </div>
          <p className="payment-panel__hint payment-panel__ghost" aria-hidden="true">
            {copy.payment.referenceHint}
          </p>
        </>
      )}
      <p className="payment-panel__feedback" aria-hidden="true" />
      <p className="payment-panel__hint payment-panel__ghost" aria-hidden="true">
        {copy.payment.tryAnotherApp}
      </p>
    </div>
  );
}

// Loading / error / ready wrapper for the UPI details used by the payment panel.
export function PaymentSection({ upi, onRetry, amount, reference = null }: PaymentSectionProps) {
  if (upi.status === 'loading') return <PaymentSkeleton hasReference={Boolean(reference)} />;
  if (upi.status === 'error') return <ErrorState message={copy.states.upiError} onRetry={onRetry} />;
  return <PaymentPanel upiId={upi.data.upi_id} amount={amount} reference={reference} />;
}
