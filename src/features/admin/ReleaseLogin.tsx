import { useCallback, useId, useRef, useState } from 'react';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { formatRupees, formatShares } from '../../lib/format';
import { useRemote } from '../guest/hooks';
import { getLoginImpact, releaseLogin } from './api';
import { formatDateTimeIST, formatPhone } from './format';
import { confirmState, expectedPhone, type LoginImpact } from './impact';
import type { DirectoryRow } from './profiles';
import type { ReleaseErrorKey, ReleaseResult } from './releaseAnswers';
import './admin.css';

// Placeholder shown while the impact loads: a login with two profiles, nothing pending, no verified money.
const GHOST_IMPACT: LoginImpact = {
  has_login: true,
  login_phone: '+919876543210',
  login_phone_masked: '+*********3210',
  login_created_at: '2026-11-20T10:00:00+00:00',
  last_sign_in_at: '2026-11-21T10:00:00+00:00',
  profiles: [
    { profile_id: 'ghost-1', full_name: 'Placeholder Name', care_of: null, status: 'ACTIVE', shares: 2 },
    { profile_id: 'ghost-2', full_name: 'Placeholder Name', care_of: null, status: 'ACTIVE', shares: 1 },
  ],
  claim_counts: { PENDING: 0, VERIFIED: 0, REJECTED: 0, REVERSED: 0 },
  verified_count: 0,
  verified_total: 0,
  active_shares: 3,
  can_release: true,
  needs_override: false,
};

interface ReleaseLoginProps {
  profile: DirectoryRow;
  onClose: () => void;
  // the release finished and the admin pressed Done: reload the list
  onReleased: () => void;
}

// Release login for the login of one profile: the impact first, a clear warning, the typed phone number, the
// verified-payments override only when it applies, and a double-submit lock. The database part and closing the
// login both run on the server (Edge Function admin-release-login); pressing the button again after a failed
// "close the login" step only repeats that step.
export function ReleaseLogin({ profile, onClose, onReleased }: ReleaseLoginProps) {
  const text = copy.admin.release;
  const inputId = useId();
  const load = useCallback(() => getLoginImpact(profile.profile_id), [profile.profile_id]);
  const { state, reload } = useRemote(load);
  const [typed, setTyped] = useState('');
  const [override, setOverride] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ReleaseErrorKey | null>(null);
  const [result, setResult] = useState<ReleaseResult | null>(null);
  const locked = useRef(false);

  async function run() {
    if (locked.current) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    const outcome = await releaseLogin(profile.profile_id, override);
    if (outcome.ok) {
      setResult({ status: outcome.status, releasedProfiles: outcome.releasedProfiles, freedShares: outcome.freedShares });
    } else {
      setError(outcome.key);
    }
    locked.current = false;
    setBusy(false);
  }

  if (result) {
    return (
      <div className="pay-row__panel release-panel" role="status">
        <p className="pay-row__panel-title">{text.doneTitle}</p>
        <p className="pay-row__panel-text">
          {result.status === 'ALREADY_RELEASED'
            ? text.doneAlready
            : fill(text.doneBody, {
                profiles: result.releasedProfiles === 1 ? copy.admin.dashboard.profileOne : fill(copy.admin.dashboard.profileMany, { count: result.releasedProfiles }),
                shares: formatShares(result.freedShares),
              })}
        </p>
        <div className="pay-row__panel-buttons">
          <button type="button" className="btn btn--primary" onClick={onReleased}>
            {text.done}
          </button>
        </div>
      </div>
    );
  }

  if (state.status === 'error') {
    return (
      <div className="pay-row__panel release-panel">
        <ErrorState message={copy.states.error} onRetry={reload} />
        <button type="button" className="btn btn--secondary" onClick={onClose}>
          {text.cancel}
        </button>
      </div>
    );
  }

  // While the impact loads, the real panel is drawn with placeholder content (same blocks, text kept in the layout
  // but drawn as blocks), so opening it does not jump when the numbers arrive.
  const ghost = state.status === 'loading';
  const impact: LoginImpact = state.status === 'ready' ? state.data : GHOST_IMPACT;
  const closeRetry = error === 'closeFailed';
  const expected = expectedPhone(impact, profile.phone_number);
  const confirm = confirmState(impact, profile.phone_number, typed, override);

  if (!impact.has_login && !closeRetry) {
    return (
      <div className="pay-row__panel release-panel">
        <Notice>{text.errors.noLogin}</Notice>
        <button type="button" className="btn btn--secondary" onClick={onClose}>
          {text.cancel}
        </button>
      </div>
    );
  }

  const counts = impact.claim_counts;

  return (
    <div className={ghost ? 'pay-row__panel release-panel is-ghost' : 'pay-row__panel release-panel'} aria-busy={ghost}>
      {ghost && (
        <span className="visually-hidden" role="status">
          {text.loading}
        </span>
      )}
      <p className="pay-row__panel-title">{text.title}</p>
      <Notice tone="error">{text.warning}</Notice>

      <dl className="prof-card__facts">
        <div>
          <dt>{text.loginLabel}</dt>
          <dd>{impact.login_phone_masked ?? '—'}</dd>
        </div>
        <div>
          <dt>{text.createdLabel}</dt>
          <dd>{formatDateTimeIST(impact.login_created_at)}</dd>
        </div>
        <div>
          <dt>{text.lastSignInLabel}</dt>
          <dd>{impact.last_sign_in_at === null ? text.neverSignedIn : formatDateTimeIST(impact.last_sign_in_at)}</dd>
        </div>
        <div>
          <dt>{text.claimsLabel}</dt>
          <dd>{fill(text.claimsLine, { pending: counts.PENDING, verified: counts.VERIFIED, rejected: counts.REJECTED, reversed: counts.REVERSED })}</dd>
        </div>
      </dl>

      <p className="pay-row__label">{text.profilesLabel}</p>
      <ul className="release-profiles">
        {impact.profiles.map((p) => (
          <li key={p.profile_id}>
            {fill(text.profileLine, {
              name: p.full_name,
              status: copy.admin.profiles.status[p.status],
              shares: p.shares === null ? text.noShares : formatShares(p.shares),
            })}
          </li>
        ))}
      </ul>
      {impact.active_shares > 0 && <p className="pay-row__field-note">{fill(text.sharesBack, { shares: formatShares(impact.active_shares) })}</p>}

      {!impact.can_release && !closeRetry && <Notice tone="error">{text.blockedPending}</Notice>}

      {impact.needs_override && (
        <p className="pay-row__warn">
          {fill(text.verifiedWarning, { count: impact.verified_count, amount: formatRupees(impact.verified_total) })}
        </p>
      )}
      {impact.needs_override && impact.can_release && !closeRetry && (
        <label className="admin-check">
          <input type="checkbox" checked={override} disabled={busy} onChange={(event) => setOverride(event.target.checked)} />
          <span>{text.overrideLabel}</span>
        </label>
      )}

      {(impact.can_release || closeRetry) &&
        (expected === null ? (
          <p className="pay-row__error">{text.noPhone}</p>
        ) : (
          <div className="admin-search">
            <label className="admin-search__label" htmlFor={inputId}>
              {fill(text.typeLabel, { phone: formatPhone(expected) })}
            </label>
            <input
              id={inputId}
              className="admin-input"
              type="tel"
              inputMode="tel"
              autoComplete="off"
              value={typed}
              disabled={busy || ghost}
              aria-invalid={typed !== '' && !confirm.typedOk}
              onChange={(event) => {
                setTyped(event.target.value);
                if (error !== 'closeFailed') setError(null);
              }}
            />
            <span className="pay-row__field-note">{text.typeHint}</span>
          </div>
        ))}

      {error && (
        <p className="pay-row__error" role="alert">
          {text.errors[error]}
        </p>
      )}

      <div className="pay-row__panel-buttons">
        {(impact.can_release || closeRetry) && (
          <button
            type="button"
            className="btn btn--danger-solid"
            disabled={ghost || busy || !(confirm.canConfirm || (closeRetry && confirm.typedOk))}
            onClick={() => void run()}
          >
            {busy ? text.working : closeRetry ? text.finish : text.yes}
          </button>
        )}
        <button type="button" className="btn btn--secondary" disabled={busy || ghost} onClick={onClose}>
          {text.cancel}
        </button>
      </div>
    </div>
  );
}
