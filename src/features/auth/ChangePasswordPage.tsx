import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router';
import { BackButton } from '../../components/ui/BackButton';
import { Card } from '../../components/ui/Card';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { useFormValidation } from '../../lib/formValidation';
import { e164FromAuthPhone } from '../../lib/phone';
import { validatePassword, type PasswordRole } from '../../lib/password';
import { GuestFooter } from '../guest/GuestFooter';
import { completePasswordChange, fetchIsAdmin } from './api';
import type { AuthErrorKey } from './errors';
import { LogoutButton } from './LogoutButton';
import { mustChangePassword } from './mustChange';
import { passwordErrorMessage, passwordHint } from './passwordMessage';
import { useAuth } from './useAuth';
import { PasswordField } from './PasswordField';
import './auth.css';

// Shown after an admin reset (must_change_password) and also reachable by any signed-in user.
export function ChangePasswordPage() {
  const navigate = useNavigate();
  const auth = useAuth();
  // After an admin reset the page is forced and works exactly as before; opened from Settings it is the voluntary flow
  // (own title, a Back link, and a confirmation on Settings afterwards).
  const forced = mustChangePassword(auth.user);
  const backTo = auth.isAdmin === true ? '/admin' : '/settings';
  // The admin keeps the stricter rule. It fails closed: anything but a confirmed donor counts as admin, and the
  // button waits until the admin check has answered (client-side only, see src/lib/password.ts).
  const roleKnown = auth.isAdmin !== null;
  const role: PasswordRole = auth.isAdmin === false ? 'donor' : 'admin';
  const ownPhone = e164FromAuthPhone(auth.user?.phone);
  const title = forced ? copy.auth.changePassword.title : copy.auth.changePassword.voluntaryTitle;
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [passwordError, setPasswordError] = useState<string | null>(null);
  const [confirmError, setConfirmError] = useState<string | null>(null);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [busy, setBusy] = useState(false);
  const validation = useFormValidation(Boolean(passwordError || confirmError));

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (busy || !roleKnown) return;
    const first = validatePassword(password, undefined, { role, phone: ownPhone });
    const second = validatePassword(password, confirm, { role, phone: ownPhone });
    setPasswordError(first.ok ? null : passwordErrorMessage(first.reason, role));
    setConfirmError(first.ok && !second.ok ? passwordErrorMessage(second.reason, role) : null);
    setErrorKey(null);
    if (!first.ok || !second.ok) {
      validation.reportInvalid();
      return;
    }
    validation.resetValidationSummary();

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
          <form ref={validation.formRef} className="auth-form" onSubmit={handleSubmit} noValidate>
            {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
            <PasswordField
              label={copy.auth.common.passwordLabel}
              hint={passwordHint(auth.isAdmin === true ? 'admin' : 'donor')}
              error={passwordError}
              autoComplete="new-password"
              value={password}
              onChange={(event) => {
                const nextPassword = event.target.value;
                setPassword(nextPassword);
                if (passwordError || confirmError) {
                  const first = validatePassword(nextPassword, undefined, { role, phone: ownPhone });
                  const second = validatePassword(nextPassword, confirm, { role, phone: ownPhone });
                  if (passwordError) setPasswordError(first.ok ? null : passwordErrorMessage(first.reason, role));
                  if (confirmError) setConfirmError(first.ok && !second.ok ? passwordErrorMessage(second.reason, role) : null);
                }
              }}
            />
            <PasswordField
              label={copy.auth.common.confirmPasswordLabel}
              error={confirmError}
              autoComplete="new-password"
              value={confirm}
              onChange={(event) => {
                const nextConfirm = event.target.value;
                setConfirm(nextConfirm);
                if (confirmError) {
                  const first = validatePassword(password, undefined, { role, phone: ownPhone });
                  const second = validatePassword(password, nextConfirm, { role, phone: ownPhone });
                  setConfirmError(first.ok && !second.ok ? passwordErrorMessage(second.reason, role) : null);
                }
              }}
            />
            <FormValidationNotice visible={validation.showSummary} />
            <button type="submit" className="btn btn--primary btn--block" disabled={busy || !roleKnown}>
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
