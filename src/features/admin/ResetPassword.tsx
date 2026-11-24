import { useEffect, useRef, useState } from 'react';
import { copy, fill } from '../../content/copy';
import { copyText } from '../../lib/clipboard';
import { resetPassword } from './api';
import { formatPhone } from './format';
import type { DirectoryRow } from './profiles';
import './admin.css';

interface ResetPasswordProps {
  profile: DirectoryRow;
  onClose: () => void;
}

type CopyState = 'idle' | 'copied' | 'failed';

// Reset password for the login of one profile: a confirm step with an identity tick, then the temporary password.
//
// The password exists ONLY in this component's state: it is shown once, never written to storage, a URL, the console
// or the audit row (the function never logs it either). It is dropped when the admin closes the panel, when the
// panel unmounts (leaving the page, collapsing the card, a filter change) and when the tab goes to the background.
export function ResetPassword({ profile, onClose }: ResetPasswordProps) {
  const text = copy.admin.reset;
  const [ticked, setTicked] = useState(false);
  const [busy, setBusy] = useState(false);
  const [password, setPassword] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [copyState, setCopyState] = useState<CopyState>('idle');
  const [hiddenNote, setHiddenNote] = useState(false);
  const locked = useRef(false);

  useEffect(() => {
    if (password === null) return undefined;
    function onVisibility() {
      if (document.visibilityState === 'hidden') {
        setPassword(null);
        setCopyState('idle');
        setHiddenNote(true);
      }
    }
    document.addEventListener('visibilitychange', onVisibility);
    return () => document.removeEventListener('visibilitychange', onVisibility);
  }, [password]);

  async function start() {
    if (locked.current || !ticked) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    setHiddenNote(false);
    const result = await resetPassword(profile.profile_id);
    if (result.ok) {
      setPassword(result.password);
    } else {
      setError(text.errors[result.key]);
    }
    locked.current = false;
    setBusy(false);
  }

  async function copyIt() {
    if (password === null) return;
    // copyText tries the clipboard API, then the older execCommand route, and never throws.
    setCopyState((await copyText(password)) ? 'copied' : 'failed');
  }

  function close() {
    setPassword(null);
    setCopyState('idle');
    onClose();
  }

  if (password !== null) {
    return (
      <div className="pay-row__panel reset-panel" role="status">
        <p className="pay-row__panel-title">{text.resultTitle}</p>
        <code className="reset-panel__password">{password}</code>
        <p className="pay-row__panel-text">{text.resultWarning}</p>
        <p className="pay-row__field-note">{text.sessionNote}</p>
        <div className="pay-row__panel-buttons">
          <button type="button" className="btn btn--primary" onClick={() => void copyIt()}>
            {copyState === 'copied' ? text.copied : text.copy}
          </button>
          <button type="button" className="btn btn--secondary" onClick={close}>
            {text.done}
          </button>
        </div>
        {copyState === 'failed' && (
          <p className="pay-row__error" role="alert">
            {text.copyFailed}
          </p>
        )}
      </div>
    );
  }

  return (
    <div className="pay-row__panel reset-panel">
      <p className="pay-row__panel-title">{text.title}</p>
      <p className="pay-row__panel-text">{fill(text.intro, { name: profile.full_name })}</p>
      <p className="pay-row__field-note">{fill(text.phone, { phone: formatPhone(profile.phone_number) })}</p>
      <label className="admin-check">
        <input type="checkbox" checked={ticked} disabled={busy} onChange={(event) => setTicked(event.target.checked)} />
        <span>{text.identity}</span>
      </label>
      {hiddenNote && <p className="pay-row__field-note">{text.hiddenAgain}</p>}
      {error && (
        <p className="pay-row__error" role="alert">
          {error}
        </p>
      )}
      <div className="pay-row__panel-buttons">
        <button type="button" className="btn btn--primary" disabled={busy || !ticked} onClick={() => void start()}>
          {busy ? text.working : text.yes}
        </button>
        <button type="button" className="btn btn--secondary" disabled={busy} onClick={onClose}>
          {text.cancel}
        </button>
      </div>
    </div>
  );
}
