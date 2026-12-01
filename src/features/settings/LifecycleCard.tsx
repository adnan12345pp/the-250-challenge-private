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

// The row of a member's group that deactivates or reactivates (rules: see lifecycle.ts, unchanged). It is the last
// row of the group: red "Deactivate this member" (no subtitle while there is nothing to explain), "Reactivate this
// member" or "Cancel deactivation" with a one-line explanation. Tapping it opens the same confirm step as before.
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

  // the subtitle only when there is something to explain (nothing for a plain active member)
  const sub =
    kind === 'blockedPending'
      ? copy.lifecycle.blockedPending
      : kind === 'scheduled'
        ? fill(copy.lifecycle.scheduledInfo, { month: formatCycleLabel(status.deactivated_from_cycle ?? '') })
        : kind === 'inactive'
          ? copy.lifecycle.inactiveInfo
          : null;

  const confirmKind = kind === 'deactivateNow' || kind === 'deactivateNext' || kind === 'inactive' ? kind : null;

  if (confirming && confirmKind) {
    return (
      <div className="settings-block lifecycle-confirm" role="group" aria-label={confirmText(status, confirmKind)}>
        <p className="lifecycle-confirm__text">{confirmText(status, confirmKind)}</p>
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
        <p className="lifecycle-confirm__error" role="alert">
          {error}
        </p>
      </div>
    );
  }

  const title =
    kind === 'scheduled'
      ? copy.lifecycle.cancelScheduled
      : kind === 'inactive'
        ? copy.lifecycle.reactivateButton
        : copy.lifecycle.deactivateButton;
  const danger = kind === 'deactivateNow' || kind === 'deactivateNext' || kind === 'blockedPending';
  // reactivating (or cancelling a scheduled deactivation) is the good direction: the brand green, not red
  const disabled = kind === 'blockedPending' || (kind === 'scheduled' && busy);

  return (
    <div className="settings-lifecycle" role="group" aria-labelledby={`${ids}-title`}>
      <h3 id={`${ids}-title`} className="visually-hidden">
        {copy.lifecycle.title}
      </h3>
      <button
        type="button"
        className={`settings-row settings-row--button${danger ? ' settings-row--danger' : ' settings-row--positive'}`}
        disabled={disabled}
        onClick={() => {
          if (kind === 'scheduled') void run(() => reactivateProfile(status.profile_id));
          else setConfirming(true);
        }}
      >
        <span className="settings-row__text">
          <span className="settings-row__title">{kind === 'scheduled' && busy ? copy.lifecycle.working : title}</span>
          {sub && <span className="settings-row__sub">{sub}</span>}
        </span>
      </button>
      {/* only drawn when there is an error: no reserved empty line */}
      <p className="settings-lifecycle__error" role="alert">
        {error}
      </p>
    </div>
  );
}
