import { useId, useRef, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { formatCycleLabel, type MyStatus } from '../dashboard/status';
import { deactivateProfile, reactivateProfile, type LifecycleOutcome } from './api';
import { confirmText, describeLifecycle, lifecycleErrorText, lifecycleResultMessage } from './lifecycle';
import './settings.css';

interface LifecycleCardProps {
  status: MyStatus;
  // called when an action starts, so an older notice does not stay next to the new result
  onStart: () => void;
  // called after a successful change: show this text and refresh
  onChanged: (notice: string) => void;
}

// Deactivate / reactivate: a quiet line at the end of the member's section (not a card of its own), with confirm text
// that depends on the payment status (rules: see lifecycle.ts). The rules and the API calls are unchanged.
export function LifecycleCard({ status, onStart, onChanged }: LifecycleCardProps) {
  const ids = useId();
  const kind = describeLifecycle(status);
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const locked = useRef(false);

  async function run(action: () => Promise<LifecycleOutcome>) {
    if (locked.current) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    onStart();
    const outcome = await action();
    locked.current = false;
    setBusy(false);
    if (outcome.ok) {
      setConfirming(false);
      onChanged(lifecycleResultMessage(outcome.result));
    } else {
      setError(lifecycleErrorText(outcome.error));
    }
  }

  const info =
    kind === 'blockedPending'
      ? copy.lifecycle.blockedPending
      : kind === 'scheduled'
        ? fill(copy.lifecycle.scheduledInfo, { month: formatCycleLabel(status.deactivated_from_cycle ?? '') })
        : kind === 'inactive'
          ? copy.lifecycle.inactiveInfo
          : copy.lifecycle.activeInfo;

  const confirmKind = kind === 'deactivateNow' || kind === 'deactivateNext' || kind === 'inactive' ? kind : null;

  return (
    <section className="lifecycle-quiet" aria-labelledby={`${ids}-title`}>
      <h2 id={`${ids}-title`} className="visually-hidden">
        {copy.lifecycle.title}
      </h2>
      <p className="lifecycle-quiet__info">{info}</p>

      {confirming && confirmKind ? (
        <div className="lifecycle-card__confirm" role="group" aria-label={confirmText(status, confirmKind)}>
          <p className="lifecycle-card__confirm-text">{confirmText(status, confirmKind)}</p>
          <button
            type="button"
            className={kind === 'inactive' ? 'btn btn--primary btn--block' : 'btn btn--danger-solid btn--block'}
            disabled={busy}
            onClick={() => void run(() => (kind === 'inactive' ? reactivateProfile(status.profile_id) : deactivateProfile(status.profile_id)))}
          >
            {busy ? copy.lifecycle.working : kind === 'inactive' ? copy.lifecycle.reactivateYes : copy.lifecycle.confirmYes}
          </button>
          <button type="button" className="btn btn--secondary btn--block" disabled={busy} onClick={() => setConfirming(false)}>
            {kind === 'inactive' ? copy.lifecycle.cancel : copy.lifecycle.keep}
          </button>
        </div>
      ) : (
        <>
          {(kind === 'deactivateNow' || kind === 'deactivateNext') && (
            <button type="button" className="lifecycle-quiet__action lifecycle-quiet__action--danger" onClick={() => setConfirming(true)}>
              {copy.lifecycle.deactivateButton}
            </button>
          )}
          {kind === 'blockedPending' && (
            <button type="button" className="lifecycle-quiet__action lifecycle-quiet__action--danger" disabled>
              {copy.lifecycle.deactivateButton}
            </button>
          )}
          {kind === 'scheduled' && (
            <button
              type="button"
              className="lifecycle-quiet__action"
              disabled={busy}
              onClick={() => void run(() => reactivateProfile(status.profile_id))}
            >
              {busy ? copy.lifecycle.working : copy.lifecycle.cancelScheduled}
            </button>
          )}
          {kind === 'inactive' && (
            <button type="button" className="lifecycle-quiet__action" onClick={() => setConfirming(true)}>
              {copy.lifecycle.reactivateButton}
            </button>
          )}
        </>
      )}

      <p className="lifecycle-quiet__error" role="alert">
        {error}
      </p>
    </section>
  );
}
