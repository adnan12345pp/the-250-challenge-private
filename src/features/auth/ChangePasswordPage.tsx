import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router';
import { BackButton } from '../../components/ui/BackButton';
import { Card } from '../../components/ui/Card';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { validatePassword } from '../../lib/password';
import { GuestFooter } from '../guest/GuestFooter';
import { completePasswordChange, fetchIsAdmin } from './api';
import type { AuthErrorKey } from './errors';
import { LogoutButton } from './LogoutButton';
import { mustChangePassword } from './mustChange';
import { useAuth } from './useAuth';
import { PasswordField } from './PasswordField';
import './auth.css';

function messageFor(reason: 'empty' | 'too_short' | 'too_long' | 'mismatch'): string {
  switch (reason) {
    case 'empty':
      return copy.auth.validation.passwordEmpty;
    case 'too_short':
      return copy.auth.validation.passwordTooShort;
    case 'too_long':
      return copy.auth.validation.passwordTooLong;
    case 'mismatch':
      return copy.auth.validation.passwordMismatch;
  }
}

// Shown after an admin reset (must_change_password) and also reachable by any signed-in user.
export function ChangePasswordPage() {
  const navigate = useNavigate();
  const auth = useAuth();
  // After an admin reset the page is forced and works exactly as before; opened from Settings it is the voluntary flow
  // (own title, a Back link, and a confirmation on Settings afterwards).
  const forced = mustChangePassword(auth.user);
  const backTo = auth.isAdmin === true ? '/admin' : '/settings';
  const title = forced ? copy.auth.changePassword.title : copy.auth.changePassword.voluntaryTitle;
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [passwordError, setPasswordError] = useState<string | null>(null);
  const [confirmError, setConfirmError] = useState<string | null>(null);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [busy, setBusy] = useState(false);

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    const first = validatePassword(password);
    const second = validatePassword(password, confirm);
    setPasswordError(first.ok ? null : messageFor(first.reason));
    setConfirmError(first.ok && !second.ok ? messageFor(second.reason) : null);
    setErrorKey(null);
    if (!first.ok || !second.ok) return;

    setBusy(true);
    const result = await completePasswordChange(password);
    if (!result.ok) {
      setBusy(false);
      setErrorKey(result.key);
      return;
    }
    setPassword('');
    setConfirm('');
    const isAdmin = await fetchIsAdmin();
    if (forced) {
      navigate(isAdmin ? '/admin' : '/dashboard', { replace: true });
    } else {
      navigate(isAdmin ? '/admin' : '/settings', { replace: true, state: isAdmin ? undefined : { notice: copy.auth.changePassword.done } });
    }
  }

  return (
    <div className={forced ? 'auth-page page-shell' : 'auth-page auth-page--back page-shell'}>
      {!forced && (
        <header className="page-header">
          <BackButton to={backTo} label={copy.auth.changePassword.back} />
          <h1 id="change-password-title" className="page-header__title">
            {title}
          </h1>
        </header>
      )}
      <main>
        <Card aria-labelledby="change-password-title">
          {forced && (
            <h1 id="change-password-title" className="auth-title">
              {title}
            </h1>
          )}
          <p className="auth-intro">{forced ? copy.auth.changePassword.intro : copy.auth.changePassword.voluntaryIntro}</p>
          <form className="auth-form" onSubmit={handleSubmit} noValidate>
            {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
            <PasswordField
              label={copy.auth.common.passwordLabel}
              hint={copy.auth.common.passwordHint}
              error={passwordError}
              autoComplete="new-password"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
            />
            <PasswordField
              label={copy.auth.common.confirmPasswordLabel}
              error={confirmError}
              autoComplete="new-password"
              value={confirm}
              onChange={(event) => setConfirm(event.target.value)}
            />
            <button type="submit" className="btn btn--primary btn--block" disabled={busy}>
              {copy.auth.changePassword.submit}
            </button>
          </form>
          <div className="auth-links">
            <LogoutButton />
          </div>
        </Card>
      </main>
      <GuestFooter />
    </div>
  );
}
