import { useRef, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { formatNumber, formatRupees } from '../../lib/format';
import { bulkReject, bulkVerify } from './api';
import type { BulkResult } from './errors';
import { MAX_BULK, selectionSummary, validateReason, type Selection } from './queue';
import { ReasonField } from './ReasonField';
import './admin.css';

type Mode = 'idle' | 'verify' | 'reject' | 'result';

interface BulkBarProps {
  selection: Selection;
  onClear: () => void;
  // something changed on the server: reload the list
  onChanged: () => void;
  // the label of the month when it is an EARLIER one, else null
  earlierMonth?: string | null;
}

// Bulk verify / reject for ticked Pending rows only. There is no "verify all": the admin ticks rows, sees the count
// and the total, and confirms that each one was checked against the account statement. The RPCs skip a claim that
// is no longer pending and report which ones; skipped rows stay ticked.
export function BulkBar({ selection, onClear, onChanged, earlierMonth = null }: BulkBarProps) {
  const text = copy.admin.payments.bulk;
  const [mode, setMode] = useState<Mode>('idle');
  const [checked, setChecked] = useState(false);
  const [reason, setReason] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<BulkResult | null>(null);
  const locked = useRef(false);

  const { count, total } = selectionSummary(selection);
  const amount = formatRupees(total);

  function back() {
    setMode('idle');
    setChecked(false);
    setReason('');
    setError(null);
  }

  async function run(kind: 'verify' | 'reject') {
    if (locked.current || count === 0) return;
    let reasonText = '';
    if (kind === 'reject') {
      const check = validateReason(reason);
      if (!check.ok) {
        setError(check.problem === 'short' ? copy.admin.errors.reasonShort : copy.admin.errors.reasonLong);
        return;
      }
      reasonText = check.value;
    }
    locked.current = true;
    setBusy(true);
    setError(null);
    const ids = [...selection.keys()];
    const outcome = kind === 'verify' ? await bulkVerify(ids) : await bulkReject(ids, reasonText);
    if (outcome.ok) {
      setResult(outcome.data);
      back();
      setMode('result');
      onChanged();
    } else {
      setError(copy.admin.errors[outcome.key]);
    }
    locked.current = false;
    setBusy(false);
  }

  if (mode === 'result' && result) {
    return (
      <section className="bulk-bar" aria-live="polite">
        <p className="bulk-bar__summary">{fill(text.resultDone, { succeeded: result.succeeded, requested: result.requested })}</p>
        {result.skipped > 0 && <p className="bulk-bar__note">{fill(text.resultSkipped, { skipped: result.skipped })}</p>}
        <button
          type="button"
          className="btn btn--secondary btn--block"
          onClick={() => {
            setResult(null);
            setMode('idle');
          }}
        >
          {text.close}
        </button>
      </section>
    );
  }

  if (count === 0) return null;

  return (
    <section className="bulk-bar" aria-label={fill(text.selected, { count: formatNumber(count) })}>
      <p className="bulk-bar__summary">
        <span>{fill(text.selected, { count: formatNumber(count) })}</span>
        <span>{fill(text.total, { amount })}</span>
      </p>

      {mode === 'idle' && (
        <>
          <p className="bulk-bar__note">{fill(text.limit, { max: MAX_BULK })}</p>
          <div className="bulk-bar__buttons">
            <button type="button" className="btn btn--primary" onClick={() => setMode('verify')}>
              {text.verifySelected}
            </button>
            <button type="button" className="btn btn--danger" onClick={() => setMode('reject')}>
              {text.rejectSelected}
            </button>
            <button type="button" className="btn btn--secondary btn--block-row" onClick={onClear}>
              {text.clear}
            </button>
          </div>
        </>
      )}

      {mode === 'verify' && (
        <>
          <p className="pay-row__panel-title">{fill(text.verifyTitle, { count: formatNumber(count), amount })}</p>
          {earlierMonth !== null && <p className="pay-row__warn">{fill(copy.admin.payments.earlier.bulkVerify, { month: earlierMonth })}</p>}
          <label className="admin-check">
            <input type="checkbox" checked={checked} disabled={busy} onChange={(event) => setChecked(event.target.checked)} />
            <span>{text.checked}</span>
          </label>
          <div className="bulk-bar__buttons">
            <button type="button" className="btn btn--primary" disabled={busy || !checked} onClick={() => void run('verify')}>
              {busy ? copy.admin.payments.working : fill(text.verifyYes, { count: formatNumber(count) })}
            </button>
            <button type="button" className="btn btn--secondary" disabled={busy} onClick={back}>
              {copy.admin.payments.cancel}
            </button>
          </div>
        </>
      )}

      {mode === 'reject' && (
        <>
          <p className="pay-row__panel-title">{fill(text.rejectTitle, { count: formatNumber(count), amount })}</p>
          {earlierMonth !== null && <p className="pay-row__warn">{fill(copy.admin.payments.earlier.bulkReject, { month: earlierMonth })}</p>}
          <ReasonField
            value={reason}
            onChange={(value) => {
              setReason(value);
              setError(null);
            }}
            error={error}
            hint={`${copy.admin.payments.reasonHintDonor} ${text.rejectNote}`}
            presets={copy.admin.payments.reasonPresets}
            disabled={busy}
          />
          <div className="bulk-bar__buttons">
            <button type="button" className="btn btn--danger-solid" disabled={busy} onClick={() => void run('reject')}>
              {busy ? copy.admin.payments.working : fill(text.rejectYes, { count: formatNumber(count) })}
            </button>
            <button type="button" className="btn btn--secondary" disabled={busy} onClick={back}>
              {copy.admin.payments.cancel}
            </button>
          </div>
        </>
      )}

      {mode !== 'reject' && error && (
        <p className="pay-row__error" role="alert">
          {error}
        </p>
      )}
    </section>
  );
}
