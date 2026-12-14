import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router';
import { BackButton } from '../../components/ui/BackButton';
import { Card } from '../../components/ui/Card';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { getEnv } from '../../lib/env';
import { useFormValidation } from '../../lib/formValidation';
import { validatePassword } from '../../lib/password';
import { formatPhoneDisplay, normalizeIndianPhone } from '../../lib/phone';
import { requestResetOtp, signOutUser, updatePassword, verifyPhoneOtp } from './api';
import { ContactOffice } from './ContactOffice';
import type { AuthErrorKey } from './errors';
import { OtpStep } from './OtpStep';
import { PasswordField } from './PasswordField';
import { passwordErrorMessage, passwordHint } from './passwordMessage';
import { TextField } from './TextField';
import './auth.css';

type Step = 'phone' | 'otp' | 'password';

// Only these two failures are shown for the "send code" step. Anything else (for example an unknown
// number) looks exactly like success, so the screen cannot be used to find out who has an account.
function isVisibleSendError(key: AuthErrorKey): boolean {
  return key === 'smsRateLimit' || key === 'network';
}

export function ForgotPasswordPage() {
  const navigate = useNavigate();
  const requireOtp = getEnv().requireOtp;

  const [step, setStep] = useState<Step>('phone');
  const [phoneText, setPhoneText] = useState('');
  const [e164, setE164] = useState('');
  const [phoneError, setPhoneError] = useState<string | null>(null);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [busy, setBusy] = useState(false);

  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [passwordError, setPasswordError] = useState<string | null>(null);
  const [confirmError, setConfirmError] = useState<string | null>(null);
  const phoneValidation = useFormValidation(Boolean(phoneError));
  const passwordValidation = useFormValidation(Boolean(passwordError || confirmError));

  async function handleSendCode(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    const parsed = normalizeIndianPhone(phoneText);
    setPhoneError(
      parsed.ok ? null : parsed.reason === 'empty' ? copy.auth.validation.phoneEmpty : copy.auth.validation.phoneInvalid,
    );
    setErrorKey(null);
    if (!parsed.ok) {
      phoneValidation.reportInvalid();
      return;
    }
    phoneValidation.resetValidationSummary();

    setBusy(true);
    const result = await requestResetOtp(parsed.e164);
    setBusy(false);
    if (!result.ok && isVisibleSendError(result.key)) {
      setErrorKey(result.key);
      return;
    }
    setE164(parsed.e164);
    setStep('otp');
  }

  async function handleNewPassword(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    const first = validatePassword(password, undefined, { phone: e164 });
    const second = validatePassword(password, confirm, { phone: e164 });
    setPasswordError(first.ok ? null : passwordErrorMessage(first.reason));
    setConfirmError(first.ok && !second.ok ? passwordErrorMessage(second.reason) : null);
    setErrorKey(null);
    if (!first.ok || !second.ok) {
      passwordValidation.reportInvalid();
      return;
    }
    passwordValidation.resetValidationSummary();

    setBusy(true);
    const result = await updatePassword(password);
    if (!result.ok) {
      setBusy(false);
      setErrorKey(result.key);
      return;
    }
    setPassword('');
    setConfirm('');
    await signOutUser();
    navigate('/login', { replace: true, state: { notice: 'passwordChanged' } });
  }

  // No SMS: the user is told to contact the Trust office (the admin resets the password).
  if (!requireOtp) {
    return (
      <main className="auth-page auth-page--back">
        <header className="page-header">
          <BackButton to="/login" label={copy.auth.forgot.toLogin} />
          <h1 id="forgot-title" className="page-header__title">
            {copy.auth.forgot.title}
          </h1>
        </header>
        <Card aria-labelledby="forgot-title">
          <div className="auth-form">
            <ContactOffice />
          </div>
        </Card>
      </main>
    );
  }

  if (step === 'otp') {
    return (
      <main className="auth-page">
        <Card aria-labelledby="forgot-otp-title">
          <h1 id="forgot-otp-title" className="auth-title">
            {copy.auth.forgot.title}
          </h1>
          <OtpStep
            intro={`${copy.auth.forgot.codeSent} ${formatPhoneDisplay(e164)}`}
            submitLabel={copy.auth.common.verify}
            onSubmit={async (token) => {
              const result = await verifyPhoneOtp(e164, token);
              if (!result.ok) return result.key;
              setStep('password');
              return null;
            }}
            onResend={async () => {
              const result = await requestResetOtp(e164);
              return !result.ok && isVisibleSendError(result.key) ? result.key : null;
            }}
          />
        </Card>
      </main>
    );
  }

  if (step === 'password') {
    return (
      <main className="auth-page">
        <Card aria-labelledby="forgot-password-title">
          <h1 id="forgot-password-title" className="auth-title">
            {copy.auth.forgot.newPasswordTitle}
          </h1>
          <form ref={passwordValidation.formRef} className="auth-form" onSubmit={handleNewPassword} noValidate>
            {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
            <PasswordField
              label={copy.auth.common.passwordLabel}
              hint={passwordHint()}
              error={passwordError}
              autoComplete="new-password"
              value={password}
              onChange={(event) => {
                const nextPassword = event.target.value;
                setPassword(nextPassword);
                if (passwordError || confirmError) {
                  const first = validatePassword(nextPassword, undefined, { phone: e164 });
                  const second = validatePassword(nextPassword, confirm, { phone: e164 });
                  if (passwordError) setPasswordError(first.ok ? null : passwordErrorMessage(first.reason));
                  if (confirmError) setConfirmError(first.ok && !second.ok ? passwordErrorMessage(second.reason) : null);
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
                  const first = validatePassword(password, undefined, { phone: e164 });
                  const second = validatePassword(password, nextConfirm, { phone: e164 });
                  setConfirmError(first.ok && !second.ok ? passwordErrorMessage(second.reason) : null);
                }
              }}
            />
            <FormValidationNotice visible={passwordValidation.showSummary} />
            <button type="submit" className="btn btn--primary btn--block" disabled={busy}>
              {copy.auth.forgot.newPasswordSubmit}
            </button>
          </form>
        </Card>
      </main>
    );
  }

  return (
    <main className="auth-page auth-page--back">
      <header className="page-header">
        <BackButton to="/login" label={copy.auth.forgot.toLogin} />
        <h1 id="forgot-title" className="page-header__title">
          {copy.auth.forgot.title}
        </h1>
      </header>
      <Card aria-labelledby="forgot-title">
        <p className="auth-intro">{copy.auth.forgot.intro}</p>
        <form ref={phoneValidation.formRef} className="auth-form" onSubmit={handleSendCode} noValidate>
          {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
          <TextField
            label={copy.auth.common.phoneLabel}
            hint={copy.auth.common.phoneHint}
            error={phoneError}
            type="tel"
            inputMode="numeric"
            autoComplete="tel"
            value={phoneText}
            onChange={(event) => {
              const nextPhone = event.target.value;
              setPhoneText(nextPhone);
              if (phoneError) {
                const check = normalizeIndianPhone(nextPhone);
                setPhoneError(check.ok ? null : check.reason === 'empty' ? copy.auth.validation.phoneEmpty : copy.auth.validation.phoneInvalid);
              }
            }}
          />
          <FormValidationNotice visible={phoneValidation.showSummary} />
          <button type="submit" className="btn btn--primary btn--block" disabled={busy}>
            {copy.auth.forgot.sendCode}
          </button>
        </form>
      </Card>
    </main>
  );
}
