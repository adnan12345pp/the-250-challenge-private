import { useRef, useState } from 'react';
import { Link } from 'react-router';
import { copy, fill } from '../../content/copy';
import { formatNumber, formatRupees } from '../../lib/format';
import { rejectClaim, reverseVerifiedPayment, verifyClaim, type ActionOutcome } from './api';
import { formatDateTimeIST, formatPhone, pluralText } from './format';
import { claimAmount, isSelectable, shownRejectionReason, validateReason, type QueueRow } from './queue';
import { ReasonField } from './ReasonField';
import '../dashboard/dashboard.css';
import './admin.css';

type Mode = 'idle' | 'verify' | 'reject' | 'reverse';

const PAYMENT_CHIP: Record<QueueRow['payment_status'], string> = {
  PENDING: 'pending',
  VERIFIED: 'verified',
  REJECTED: 'rejected',
  REVERSED: 'notpaid',
  NOT_PAID: 'notpaid',
};

interface PaymentCardProps {
  row: QueueRow;
  selected: boolean;
  onToggle: (row: QueueRow) => void;
  // an action finished: say what happened (or nothing, to just refresh the list)
  onDone: (notice: string | null) => void;
  // the label of the month ("November 2026") when it is an EARLIER one, else null
  earlierMonth?: string | null;
  // loading placeholder: same card, nothing clickable
  ghost?: boolean;
}

// One profile's payment in the shown month. The reference is shown next to the UTR as a hint; no button here ever
// acts on a reference, and every action asks again (inline, no modal) before it calls the database.
export function PaymentCard({ row, selected, onToggle, onDone, earlierMonth = null, ghost = false }: PaymentCardProps) {
  const [mode, setMode] = useState<Mode>('idle');
  const [reason, setReason] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const locked = useRef(false);

  const amount = formatRupees(claimAmount(row));
  const payment = copy.admin.payments;
  const hasClaim = row.claim_id !== null;
  const canVerify = row.payment_status === 'PENDING' && row.claim_id !== null;
  const canReverse = row.payment_status === 'VERIFIED' && row.verified_payment_id !== null;
  const reasonShown = row.payment_status === 'REJECTED' ? shownRejectionReason(row) : null;

  function close() {
    setMode('idle');
    setReason('');
    setError(null);
  }

  async function run(action: () => Promise<ActionOutcome>, notice: string) {
    if (locked.current) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    const result = await action();
    if (result.ok) {
      close();
      onDone(notice);
    } else {
      setError(copy.admin.errors[result.key]);
      // someone else already handled it: show the real state
      if (result.key === 'alreadyHandled') onDone(null);
    }
    locked.current = false;
    setBusy(false);
  }

  function submitReason(call: (text: string) => Promise<ActionOutcome>, notice: string) {
    const check = validateReason(reason);
    if (!check.ok) {
      setError(check.problem === 'short' ? copy.admin.errors.reasonShort : copy.admin.errors.reasonLong);
      return;
    }
    void run(() => call(check.value), notice);
  }

  return (
    <li className={ghost ? 'pay-row is-ghost' : 'pay-row'} aria-hidden={ghost || undefined}>
      <div className="pay-row__check">
        {!ghost && isSelectable(row) && (
          <label className="admin-check">
            <input
              type="checkbox"
              checked={selected}
              disabled={busy || mode !== 'idle'}
              aria-label={fill(payment.selectRow, { name: row.full_name })}
              onChange={() => onToggle(row)}
            />
          </label>
        )}
      </div>

      <div className="pay-row__donor">
        <p className="pay-row__name">{row.full_name}</p>
        <p className="pay-row__meta">
          {row.care_of ? `${fill(payment.careOf, { name: row.care_of })} · ` : ''}
          {formatPhone(row.phone_number)}
        </p>
      </div>

      <div className="pay-row__status">
        <span className={`status-chip status-chip--${PAYMENT_CHIP[row.payment_status]}`}>{payment.status[row.payment_status]}</span>
        {row.profile_status !== 'ACTIVE' && (
          <span className="status-chip status-chip--deactivated">{payment.status[row.profile_status]}</span>
        )}
      </div>

      <dl className="pay-row__figures">
        <div>
          <dt>{payment.shares}</dt>
          <dd>{formatNumber(row.shares)}</dd>
        </div>
        <div>
          <dt>{payment.amount}</dt>
          <dd>{formatRupees(row.expected_amount)}</dd>
        </div>
      </dl>

      <div className="pay-row__payment">
        {hasClaim && (
          <div className="pay-row__line">
            <span className="pay-row__label">{payment.utrLabel}</span>
            <span className="pay-row__utr">{row.reference_no ?? payment.noUtr}</span>
          </div>
        )}
        <div className="pay-row__line">
          <span className="pay-row__label">{payment.refLabel}</span>
          <span className="pay-row__ref">{row.payment_ref ?? payment.noRef}</span>
        </div>
        {hasClaim && <p className="pay-row__time">{fill(payment.reported, { date: formatDateTimeIST(row.claim_created_at) })}</p>}
        {row.utr_other_claims > 0 && row.reference_no && (
          <div className="pay-row__warn">
            <span>{pluralText(row.utr_other_claims, payment.duplicateOne, payment.duplicateMany)}</span>
            {/* History searches every month, so the other claim is found wherever it is */}
            <Link to={`/admin/history?month=all&q=${encodeURIComponent(row.reference_no)}`}>{payment.findDuplicate}</Link>
          </div>
        )}
        {reasonShown && <p className="pay-row__reason">{fill(payment.rejectedReason, { reason: reasonShown })}</p>}
      </div>

      <div className="pay-row__actions">
        {mode === 'idle' && canVerify && (
          <>
            <button type="button" className="btn btn--primary" disabled={ghost} onClick={() => setMode('verify')}>
              {payment.verify}
            </button>
            <button type="button" className="btn btn--danger" disabled={ghost} onClick={() => setMode('reject')}>
              {payment.reject}
            </button>
          </>
        )}
        {mode === 'idle' && canReverse && (
          <button type="button" className="btn btn--danger" disabled={ghost} onClick={() => setMode('reverse')}>
            {payment.reverse}
          </button>
        )}
      </div>

      <div className="pay-row__panel">
        {mode === 'verify' && (
          <>
            <p className="pay-row__panel-text">
              {row.reference_no
                ? fill(payment.verifyConfirmUtr, { amount, utr: row.reference_no })
                : fill(payment.verifyConfirmNoUtr, { amount, name: row.full_name })}
            </p>
            {earlierMonth !== null && <p className="pay-row__warn">{fill(payment.earlier.verify, { month: earlierMonth })}</p>}
            <div className="pay-row__panel-buttons">
              <button
                type="button"
                className="btn btn--primary"
                disabled={busy}
                onClick={() => row.claim_id && void run(() => verifyClaim(row.claim_id as string), payment.notices.verified)}
              >
                {busy ? payment.working : payment.verifyYes}
              </button>
              <button type="button" className="btn btn--secondary" disabled={busy} onClick={close}>
                {payment.cancel}
              </button>
            </div>
          </>
        )}

        {mode === 'reject' && (
          <>
            <p className="pay-row__panel-title">{payment.rejectIntro}</p>
            {earlierMonth !== null && <p className="pay-row__warn">{fill(payment.earlier.reject, { month: earlierMonth })}</p>}
            <ReasonField
              value={reason}
              onChange={(value) => {
                setReason(value);
                setError(null);
              }}
              error={error}
              hint={payment.reasonHintDonor}
              presets={payment.reasonPresets}
              disabled={busy}
            />
            <div className="pay-row__panel-buttons">
              <button
                type="button"
                className="btn btn--danger-solid"
                disabled={busy}
                onClick={() => row.claim_id && submitReason((text) => rejectClaim(row.claim_id as string, text), payment.notices.rejected)}
              >
                {busy ? payment.working : payment.rejectYes}
              </button>
              <button type="button" className="btn btn--secondary" disabled={busy} onClick={close}>
                {payment.cancel}
              </button>
            </div>
          </>
        )}

        {mode === 'reverse' && (
          <>
            <p className="pay-row__panel-title">{payment.reverseIntro}</p>
            {earlierMonth !== null && <p className="pay-row__warn">{fill(payment.earlier.reverse, { month: earlierMonth })}</p>}
            <p className="pay-row__panel-text">{earlierMonth === null ? payment.reverseBody : payment.earlier.reverseBody}</p>
            <ReasonField
              value={reason}
              onChange={(value) => {
                setReason(value);
                setError(null);
              }}
              error={error}
              hint={payment.reverseReasonHint}
              disabled={busy}
            />
            <div className="pay-row__panel-buttons">
              <button
                type="button"
                className="btn btn--danger-solid"
                disabled={busy}
                onClick={() =>
                  row.verified_payment_id &&
                  submitReason(
                    (text) => reverseVerifiedPayment(row.verified_payment_id as string, text),
                    earlierMonth === null ? payment.notices.reversed : fill(payment.earlier.reversed, { month: earlierMonth }),
                  )
                }
              >
                {busy ? payment.working : payment.reverseYes}
              </button>
              <button type="button" className="btn btn--secondary" disabled={busy} onClick={close}>
                {payment.cancel}
              </button>
            </div>
          </>
        )}

        {mode === 'verify' && error && (
          <p className="pay-row__error" role="alert">
            {error}
          </p>
        )}
      </div>
    </li>
  );
}
