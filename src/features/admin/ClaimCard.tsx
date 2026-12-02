import { useRef, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { formatRupees } from '../../lib/format';
import { formatCycleLabel } from '../dashboard/status';
import { reverseVerifiedPayment } from './api';
import { formatDateTimeIST, formatPhone } from './format';
import { historyReason, isPreviousMonth, type ClaimStatus, type HistoryRow } from './history';
import { validateReason } from './queue';
import { ReasonField } from './ReasonField';
import '../dashboard/dashboard.css';
import './admin.css';

const CHIP: Record<ClaimStatus, string> = {
  PENDING: 'pending',
  VERIFIED: 'verified',
  REJECTED: 'rejected',
  REVERSED: 'notpaid',
};

interface ClaimCardProps {
  row: HistoryRow;
  // the month "now" on the Trust's clock, for the earlier-month warning
  currentCycle: string;
  onDone: (notice: string | null) => void;
  ghost?: boolean;
}

// One payment report of any month. Only a verified payment can be reversed from here.
export function ClaimCard({ row, currentCycle, onDone, ghost = false }: ClaimCardProps) {
  const text = copy.admin.history;
  const payments = copy.admin.payments;
  const [reversing, setReversing] = useState(false);
  const [reason, setReason] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const locked = useRef(false);

  const reasonShown = historyReason(row);
  const older = isPreviousMonth(row.cycle_id, currentCycle);
  const month = formatCycleLabel(row.cycle_id);

  function close() {
    setReversing(false);
    setReason('');
    setError(null);
  }

  async function reverse() {
    if (locked.current || row.verified_payment_id === null) return;
    const check = validateReason(reason);
    if (!check.ok) {
      setError(check.problem === 'short' ? copy.admin.errors.reasonShort : copy.admin.errors.reasonLong);
      return;
    }
    locked.current = true;
    setBusy(true);
    setError(null);
    const result = await reverseVerifiedPayment(row.verified_payment_id, check.value);
    if (result.ok) {
      close();
      onDone(older ? fill(payments.earlier.reversed, { month }) : payments.notices.reversed);
    } else {
      setError(copy.admin.errors[result.key]);
      if (result.key === 'alreadyHandled') onDone(null);
    }
    locked.current = false;
    setBusy(false);
  }

  return (
    <li className={ghost ? 'prof-card is-ghost' : 'prof-card'} aria-hidden={ghost || undefined}>
      <div className="prof-card__head">
        <div className="prof-card__who">
          <p className="pay-row__name">{row.full_name}</p>
          <p className="pay-row__meta">
            {row.care_of ? `${fill(text.careOf, { name: row.care_of })} · ` : ''}
            {formatPhone(row.phone_number)}
          </p>
        </div>
        <span className={`status-chip status-chip--${CHIP[row.status]}`}>{payments.status[row.status]}</span>
      </div>

      <dl className="prof-card__facts">
        <div>
          <dt>{text.month}</dt>
          <dd>{month}</dd>
        </div>
        <div>
          <dt>{text.amount}</dt>
          <dd>{formatRupees(row.claimed_amount)}</dd>
        </div>
        <div>
          <dt>{text.utrLabel}</dt>
          <dd className="pay-row__utr">{row.reference_no ?? text.noUtr}</dd>
        </div>
        <div>
          <dt>{text.refLabel}</dt>
          <dd className="pay-row__ref">{row.payment_ref ?? '—'}</dd>
        </div>
      </dl>

      <p className="pay-row__time">{fill(text.reported, { date: formatDateTimeIST(row.claim_created_at) })}</p>
      {row.verified_at && row.status === 'VERIFIED' && (
        <p className="pay-row__time">{fill(text.verifiedAt, { date: formatDateTimeIST(row.verified_at) })}</p>
      )}
      {reasonShown && <p className="pay-row__reason">{fill(text.reason, { reason: reasonShown })}</p>}

      {row.status === 'VERIFIED' && row.verified_payment_id !== null && !reversing && (
        <div className="prof-card__actions">
          <button type="button" className="btn btn--danger" disabled={ghost} onClick={() => setReversing(true)}>
            {text.reverse}
          </button>
        </div>
      )}

      {reversing && (
        <div className="pay-row__panel">
          <p className="pay-row__panel-title">{payments.reverseIntro}</p>
          {older && <p className="pay-row__warn">{fill(text.previousMonthWarning, { month })}</p>}
          {older && <p className="pay-row__warn">{fill(payments.earlier.reverse, { month })}</p>}
          {/* an earlier month is closed: no "the donor can report a new payment" there */}
          <p className="pay-row__panel-text">{older ? payments.earlier.reverseBody : payments.reverseBody}</p>
          <ReasonField
            value={reason}
            onChange={(value) => {
              setReason(value);
              setError(null);
            }}
            error={error}
            hint={payments.reverseReasonHint}
            disabled={busy}
          />
          <div className="pay-row__panel-buttons">
            <button type="button" className="btn btn--danger-solid" disabled={busy} onClick={() => void reverse()}>
              {busy ? payments.working : payments.reverseYes}
            </button>
            <button type="button" className="btn btn--secondary" disabled={busy} onClick={close}>
              {payments.cancel}
            </button>
          </div>
        </div>
      )}
    </li>
  );
}
