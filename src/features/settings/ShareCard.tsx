import { useId, useRef, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { formatNumber, formatShares } from '../../lib/format';
import { SHARE_PRICE_RUPEES, formatCycleLabel, type MyStatus } from '../dashboard/status';
import { requestShareChange } from './api';
import {
  effectiveText,
  nextCycleOf,
  planShareChange,
  shareBaseline,
  shareBounds,
  shareChangeAllowed,
  shareErrorText,
  shareResultMessage,
} from './shares';
import '../auth/auth.css';
import './settings.css';

interface ShareCardProps {
  status: MyStatus;
  // shares still free in the campaign (public stats); null when the stats could not be loaded
  remaining: number | null;
  onRetryStats: () => void;
  // called when a save starts, so a notice from an earlier change does not stay next to a new result
  onStart: () => void;
  // called after a successful change: show this text and refresh the status
  onChanged: (notice: string) => void;
}

// The share stepper. Explicit Save, with a line that says when the change takes effect.
export function ShareCard({ status, remaining, onRetryStats, onStart, onChanged }: ShareCardProps) {
  const ids = useId();
  const baseline = shareBaseline(status);
  const bounds = shareBounds(status, remaining);
  const allowed = shareChangeAllowed(status);

  const [target, setTarget] = useState(baseline);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const locked = useRef(false);

  const value = Math.min(Math.max(target, bounds.min), bounds.max);
  const plan = planShareChange(status, value);
  const changed = value !== baseline;
  const canSave = allowed && changed && !busy && !plan.blocked;

  async function submit(shares: number) {
    if (locked.current) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    onStart();
    const outcome = await requestShareChange(status.profile_id, shares);
    locked.current = false;
    setBusy(false);
    if (outcome.ok) {
      onChanged(shareResultMessage(outcome.result));
    } else {
      setError(shareErrorText(outcome.error));
    }
  }

  return (
    <div className="settings-block share-block" role="group" aria-labelledby={`${ids}-title`}>
      <h3 id={`${ids}-title`} className="share-block__title">
        {copy.settings.sharesTitle}
      </h3>
      <p className="share-block__hint">{copy.settings.sharesHint}</p>

      <div className="auth-stepper share-block__stepper">
        <button
          type="button"
          className="btn btn--secondary auth-stepper__button"
          aria-label={copy.settings.decrease}
          disabled={!allowed || busy || value <= bounds.min}
          onClick={() => setTarget(value - 1)}
        >
          −
        </button>
        <output className="auth-stepper__value" aria-live="polite">
          {value}
        </output>
        <button
          type="button"
          className="btn btn--secondary auth-stepper__button"
          aria-label={copy.settings.increase}
          disabled={!allowed || busy || value >= bounds.max}
          onClick={() => setTarget(value + 1)}
        >
          +
        </button>
      </div>

      <p className="share-block__amount">{fill(copy.settings.amountLine, { amount: formatNumber(plan.targetAmount) })}</p>

      <p className="share-block__effective" aria-live="polite">
        {allowed ? effectiveText(plan, status) : copy.settings.inactiveNote}
      </p>

      {remaining === null && allowed && (
        <p className="share-block__line">
          {copy.settings.statsError}{' '}
          <button type="button" className="share-card__link" onClick={onRetryStats}>
            {copy.states.retry}
          </button>
        </p>
      )}

      {/* the scheduled change is only repeated here while the stepper shows something else: when it shows the
          scheduled number, the line above ("Takes effect from ...") already says it */}
      {status.next_shares !== null && value !== status.next_shares && (
        <p className="share-block__line share-block__queued">
          {fill(copy.settings.queuedNote, {
            shares: formatShares(status.next_shares),
            amount: formatNumber(status.next_shares * SHARE_PRICE_RUPEES),
            month: formatCycleLabel(nextCycleOf(status.cycle_id)),
          })}
        </p>
      )}

      {/* only drawn when there is an error: no reserved empty line */}
      <p className="share-block__error" role="alert">
        {error}
      </p>

      <button type="button" className="btn btn--primary btn--block share-block__save" disabled={!canSave} onClick={() => void submit(value)}>
        {busy ? copy.settings.saving : copy.settings.save}
      </button>

      {status.next_shares !== null && allowed && (
        <button
          type="button"
          className="btn btn--secondary btn--block share-block__cancel"
          disabled={busy}
          onClick={() => void submit(status.shares ?? bounds.min)}
        >
          {copy.settings.cancelQueued}
        </button>
      )}
    </div>
  );
}
