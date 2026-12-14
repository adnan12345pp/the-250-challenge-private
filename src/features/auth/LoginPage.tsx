import { useState, type FormEvent } from 'react';
import { Link, useLocation, useNavigate } from 'react-router';
import { Card } from '../../components/ui/Card';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { getEnv } from '../../lib/env';
import { useFormValidation } from '../../lib/formValidation';
import { normalizeIndianPhone } from '../../lib/phone';
import { InstallCard } from '../install/InstallCard';
import { fetchIsAdmin, signInWithPhonePassword } from './api';
import { CaptchaBox } from './CaptchaBox';
import { ContactOffice } from './ContactOffice';
import type { AuthErrorKey } from './errors';
import { postLoginTarget } from './redirect';
import { PasswordField } from './PasswordField';
import { TextField } from './TextField';
import { useTurnstile } from './useTurnstile';
import './auth.css';

export function LoginPage() {
  const navigate = useNavigate();
  const location = useLocation();
  const locationState = (location.state ?? null) as { from?: unknown; notice?: unknown } | null;
  const env = getEnv();
  const captcha = useTurnstile(env.turnstileSiteKey);

  const [phone, setPhone] = useState('');
  const [password, setPassword] = useState('');
  const [phoneError, setPhoneError] = useState<string | null>(null);
  const [passwordError, setPasswordError] = useState<string | null>(null);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [busy, setBusy] = useState(false);
  const validation = useFormValidation(Boolean(phoneError || passwordError));

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    if (captcha.enabled && !captcha.token) return;

    const parsed = normalizeIndianPhone(phone);
    setPhoneError(
      parsed.ok ? null : parsed.reason === 'empty' ? copy.auth.validation.phoneEmpty : copy.auth.validation.phoneInvalid,
    );
    setPasswordError(password === '' ? copy.auth.validation.passwordEmpty : null);
    setErrorKey(null);
    if (!parsed.ok || password === '') {
      validation.reportInvalid();
      return;
    }
    validation.resetValidationSummary();

    setBusy(true);
    const result = await signInWithPhonePassword(parsed.e164, password, captcha.token);
    captcha.reset(); // the token is single use
    if (!result.ok) {
      setBusy(false);
      setErrorKey(result.key);
      return;
    }
    const isAdmin = await fetchIsAdmin();
    navigate(
      postLoginTarget({ isAdmin, from: locationState?.from, mustChange: result.data.mustChangePassword }),
      { replace: true },
    );
  }

  return (
    <main className="auth-page">
      <Card aria-labelledby="login-title">
        <h1 id="login-title" className="auth-title">
          {copy.auth.login.title}
        </h1>
        <p className="auth-intro">{copy.auth.login.intro}</p>
        <form ref={validation.formRef} className="auth-form" onSubmit={handleSubmit} noValidate>
          {locationState?.notice === 'passwordChanged' && <Notice>{copy.auth.login.passwordChanged}</Notice>}
          {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
          <TextField
            label={copy.auth.common.phoneLabel}
            hint={copy.auth.common.phoneHint}
            error={phoneError}
            type="tel"
            inputMode="numeric"
            autoComplete="username"
            value={phone}
            onChange={(event) => {
              const nextPhone = event.target.value;
              setPhone(nextPhone);
              if (phoneError) {
                const check = normalizeIndianPhone(nextPhone);
                setPhoneError(check.ok ? null : check.reason === 'empty' ? copy.auth.validation.phoneEmpty : copy.auth.validation.phoneInvalid);
              }
            }}
          />
          <PasswordField
            label={copy.auth.common.passwordLabel}
            error={passwordError}
            autoComplete="current-password"
            value={password}
            onChange={(event) => {
              const nextPassword = event.target.value;
              setPassword(nextPassword);
              if (passwordError) {
                setPasswordError(nextPassword === '' ? copy.auth.validation.passwordEmpty : null);
              }
            }}
          />
          <CaptchaBox captcha={captcha} />
          <FormValidationNotice visible={validation.showSummary} />
          <button
            type="submit"
            className="btn btn--primary btn--block"
            disabled={busy || (captcha.enabled && !captcha.token)}
          >
            {copy.auth.login.submit}
          </button>
        </form>
        {env.requireOtp ? (
          <p className="auth-links">
            <Link to="/forgot-password">{copy.auth.login.forgotLink}</Link>
          </p>
        ) : (
          <div className="auth-links">
            <ContactOffice />
          </div>
        )}
        <p className="auth-links">
          <Link to="/signup">{copy.auth.login.toSignup}</Link>
        </p>
        <p className="auth-links auth-links--privacy">
          <Link to="/privacy">{copy.pages.privacyLink}</Link>
        </p>
      </Card>
      <InstallCard placement="quick" />
    </main>
  );
}
