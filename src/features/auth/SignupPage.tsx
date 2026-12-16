import { useRef, useState, type FormEvent } from 'react';
import { Link, useNavigate } from 'react-router';
import trustEducation from '../../assets/trust-education.webp';
import { BottomNav } from '../../components/ui/BottomNav';
import { Card } from '../../components/ui/Card';
import { TopNav } from '../../components/ui/TopNav';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy, fill } from '../../content/copy';
import { getEnv } from '../../lib/env';
import { formatNumber } from '../../lib/format';
import { useFormValidation } from '../../lib/formValidation';
import { formatPhoneDisplay, normalizeIndianPhone } from '../../lib/phone';
import { validatePassword } from '../../lib/password';
import { getPublicStats } from '../guest/api';
import { usePublicStats } from '../guest/hooks';
import {
  registerProfileSafely,
  resendSignupOtp,
  signUpWithPhone,
  verifyPhoneOtp,
  type RegisterProfileInput,
} from './api';
import { CaptchaBox } from './CaptchaBox';
import type { AuthErrorKey } from './errors';
import { OtpStep } from './OtpStep';
import { SharesSection } from './SharesSection';
import { PasswordField } from './PasswordField';
import { PhoneVerifyNote } from './PhoneVerifyNote';
import { passwordErrorMessage, passwordHint } from './passwordMessage';
import { TextField } from './TextField';
import { useTurnstile } from './useTurnstile';
import { validateCareOf, validateFullName, validateShares } from './validation';
import './auth.css';

type Step = 'form' | 'otp' | 'registering' | 'registerError';

interface Pending {
  phone: string;
  input: RegisterProfileInput;
}

interface FieldErrors {
  name: string | null;
  careOf: string | null;
  phone: string | null;
  password: string | null;
  confirm: string | null;
  shares: string | null;
  accepted: string | null;
}

const NO_ERRORS: FieldErrors = {
  name: null,
  careOf: null,
  phone: null,
  password: null,
  confirm: null,
  shares: null,
  accepted: null,
};

export function SignupPage() {
  const navigate = useNavigate();
  const stats = usePublicStats();
  const env = getEnv();
  const captcha = useTurnstile(env.turnstileSiteKey);

  const [step, setStep] = useState<Step>('form');
  const [name, setName] = useState('');
  const [careOf, setCareOf] = useState('');
  const [phone, setPhone] = useState('');
  const [password, setPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [shares, setShares] = useState(1);
  const [accepted, setAccepted] = useState(false);
  const [errors, setErrors] = useState<FieldErrors>(NO_ERRORS);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [busy, setBusy] = useState(false);
  const [registerKind, setRegisterKind] = useState<'network' | 'generic' | 'maxProfiles' | 'loginInactive' | 'duplicateMember'>('generic');
  const validation = useFormValidation();

  // The account data needed after the code is verified. In memory only; the password is not kept.
  const pending = useRef<Pending | null>(null);
  const attempted = useRef(false);

  async function runRegistration() {
    const current = pending.current;
    if (!current) return;
    setStep('registering');
    const outcome = await registerProfileSafely(current.input, attempted.current);
    attempted.current = true;
    if (outcome.ok) {
      navigate('/dashboard', { replace: true });
    } else if (outcome.kind === 'capacity') {
      // The account stays; the dashboard offers to finish registration with fewer shares.
      navigate('/dashboard', { replace: true, state: { notice: 'capacity' } });
    } else {
      setRegisterKind(outcome.kind);
      setStep('registerError');
    }
  }

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (busy || stats.state.status !== 'ready') return;
    if (captcha.enabled && !captcha.token) return;

    const nameCheck = validateFullName(name);
    const careOfCheck = validateCareOf(careOf);
    const phoneCheck = normalizeIndianPhone(phone);
    const ownPhone = phoneCheck.ok ? phoneCheck.e164 : null;
    const passwordCheck = validatePassword(password, undefined, { phone: ownPhone });
    const confirmCheck = validatePassword(password, confirm, { phone: ownPhone });
    const sharesCheck = validateShares(shares, stats.state.data.shares_remaining);

    const next: FieldErrors = {
      name: nameCheck.ok
        ? null
        : nameCheck.reason === 'too_short'
          ? copy.auth.validation.nameTooShort
          : copy.auth.validation.nameTooLong,
      careOf: careOfCheck.ok ? null : copy.auth.validation.careOfTooLong,
      phone: phoneCheck.ok
        ? null
        : phoneCheck.reason === 'empty'
          ? copy.auth.validation.phoneEmpty
          : copy.auth.validation.phoneInvalid,
      password: passwordCheck.ok ? null : passwordErrorMessage(passwordCheck.reason),
      confirm: passwordCheck.ok && !confirmCheck.ok ? passwordErrorMessage(confirmCheck.reason) : null,
      shares: sharesCheck.ok
        ? null
        : sharesCheck.reason === 'none_available'
          ? copy.auth.signup.noShares
          : sharesCheck.reason === 'above_remaining'
            ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(stats.state.data.shares_remaining) })
            : copy.auth.signup.noShares,
      accepted: accepted ? null : copy.auth.validation.commitmentRequired,
    };
    setErrors(next);
    setErrorKey(null);
    if (!nameCheck.ok || !careOfCheck.ok || !phoneCheck.ok || !passwordCheck.ok || !confirmCheck.ok || !sharesCheck.ok || !accepted) {
      validation.reportInvalid();
      return;
    }

    setBusy(true);

    // Re-check capacity right before creating the account.
    let remaining: number;
    try {
      remaining = (await getPublicStats()).shares_remaining;
    } catch {
      setBusy(false);
      setErrorKey('generic');
      return;
    }
    const fresh = validateShares(shares, remaining);
    if (!fresh.ok) {
      setBusy(false);
      setErrors({
        ...NO_ERRORS,
        shares:
          fresh.reason === 'above_remaining'
            ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(remaining) })
            : copy.auth.signup.noShares,
      });
      validation.reportInvalid();
      stats.reload();
      return;
    }

    const result = await signUpWithPhone(phoneCheck.e164, password, captcha.token);
    captcha.reset(); // the token is single use
    if (!result.ok) {
      setBusy(false);
      setErrorKey(result.key);
      return;
    }

    setPassword('');
    setConfirm('');
    pending.current = {
      phone: phoneCheck.e164,
      input: { fullName: nameCheck.value, careOf: careOfCheck.value, phone: phoneCheck.e164, shares },
    };
    setBusy(false);
    if (result.data.sessionStarted) {
      void runRegistration();
    } else if (env.requireOtp) {
      setStep('otp');
    } else {
      // The server still asks for phone confirmation while this build does not: out of step.
      setErrorKey('signupUnavailable');
    }
  }

  const remaining = stats.state.status === 'ready' ? stats.state.data.shares_remaining : 0;

  if (step === 'otp' && pending.current) {
    const { phone: e164 } = pending.current;
    return (
      <main className="auth-page">
        <Card aria-labelledby="signup-otp-title">
          <h1 id="signup-otp-title" className="auth-title">
            {copy.auth.signup.otpTitle}
          </h1>
          <OtpStep
            intro={fill(copy.auth.signup.otpIntro, { phone: formatPhoneDisplay(e164) })}
            submitLabel={copy.auth.common.verify}
            onSubmit={async (token) => {
              const result = await verifyPhoneOtp(e164, token);
              if (!result.ok) return result.key;
              void runRegistration();
              return null;
            }}
            onResend={async () => {
              const result = await resendSignupOtp(e164);
              return result.ok ? null : result.key;
            }}
          />
        </Card>
      </main>
    );
  }

  if (step === 'registering') {
    return (
      <main className="auth-page">
        <Card>
          <p className="auth-intro" role="status">
            {copy.auth.signup.creatingProfile}
          </p>
        </Card>
      </main>
    );
  }

  if (step === 'registerError') {
    return (
      <main className="auth-page">
        <Card>
          <div className="auth-form">
            <Notice tone="error">
              {copy.auth.signup.registerFailed} {copy.auth.errors[registerKind]}
            </Notice>
            <button type="button" className="btn btn--primary btn--block" onClick={() => void runRegistration()}>
              {copy.auth.signup.retry}
            </button>
          </div>
        </Card>
      </main>
    );
  }

  return (
    <>
      <TopNav />
      <main className="auth-page auth-page--split">
        <div className="auth-split">
          <aside className="card auth-visual">
            <img className="auth-visual__img" src={trustEducation} alt={copy.brand.trustName} decoding="async" />
            <div className="auth-visual__meta">
              <p className="auth-visual__title">{copy.brand.trustName}</p>
              <p className="auth-visual__sub">{copy.brand.tagline}</p>
              <span className="auth-visual__pill">{copy.campaign.pricing}</span>
            </div>
          </aside>
          <div className="auth-split__form">
            <Card aria-labelledby="signup-title">
        <h1 id="signup-title" className="auth-title">
          {copy.auth.signup.title}
        </h1>
        <p className="auth-intro">{copy.auth.signup.intro}</p>

        {stats.state.status === 'loading' && (
          <div className="auth-form">
            <span className="visually-hidden" role="status">
              {copy.states.loading}
            </span>
            <Skeleton variant="control" />
            <Skeleton variant="control" />
            <Skeleton variant="control" />
          </div>
        )}

        {stats.state.status === 'error' && <ErrorState message={copy.states.error} onRetry={stats.reload} />}

        {stats.state.status === 'ready' && (
          <form ref={validation.formRef} className="auth-form" onSubmit={handleSubmit} noValidate>
            {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
            {remaining < 1 && <Notice>{copy.auth.signup.noShares}</Notice>}
            <TextField
              label={copy.auth.signup.nameLabel}
              error={errors.name}
              type="text"
              autoComplete="name"
              value={name}
              onChange={(event) => {
                const nextName = event.target.value;
                setName(nextName);
                if (errors.name) {
                  const check = validateFullName(nextName);
                  setErrors((prev) => ({
                    ...prev,
                    name: check.ok ? null : check.reason === 'too_short' ? copy.auth.validation.nameTooShort : copy.auth.validation.nameTooLong,
                  }));
                }
              }}
            />
            <TextField
              label={copy.auth.signup.careOfLabel}
              hint={copy.auth.signup.careOfHint}
              placeholder={copy.auth.signup.careOfPlaceholder}
              error={errors.careOf}
              type="text"
              autoComplete="off"
              value={careOf}
              onChange={(event) => {
                const nextCareOf = event.target.value;
                setCareOf(nextCareOf);
                if (errors.careOf) {
                  const check = validateCareOf(nextCareOf);
                  setErrors((prev) => ({ ...prev, careOf: check.ok ? null : copy.auth.validation.careOfTooLong }));
                }
              }}
            />
            <TextField
              label={copy.auth.common.phoneLabel}
              hint={copy.auth.common.phoneHint}
              hintAction={<PhoneVerifyNote />}
              error={errors.phone}
              type="tel"
              inputMode="numeric"
              autoComplete="tel-national"
              value={phone}
              onChange={(event) => {
                const nextPhone = event.target.value;
                setPhone(nextPhone);
                if (errors.phone) {
                  const check = normalizeIndianPhone(nextPhone);
                  setErrors((prev) => ({
                    ...prev,
                    phone: check.ok ? null : check.reason === 'empty' ? copy.auth.validation.phoneEmpty : copy.auth.validation.phoneInvalid,
                  }));
                }
              }}
            />
            <PasswordField
              label={copy.auth.common.passwordLabel}
              hint={passwordHint()}
              error={errors.password}
              autoComplete="new-password"
              value={password}
              onChange={(event) => {
                const nextPassword = event.target.value;
                setPassword(nextPassword);
                if (errors.password || errors.confirm) {
                  const phoneCheck = normalizeIndianPhone(phone);
                  const ownPhone = phoneCheck.ok ? phoneCheck.e164 : null;
                  const passCheck = validatePassword(nextPassword, undefined, { phone: ownPhone });
                  const confCheck = validatePassword(nextPassword, confirm, { phone: ownPhone });
                  setErrors((prev) => ({
                    ...prev,
                    password: prev.password ? (passCheck.ok ? null : passwordErrorMessage(passCheck.reason)) : null,
                    confirm: prev.confirm ? (passCheck.ok && !confCheck.ok ? passwordErrorMessage(confCheck.reason) : null) : null,
                  }));
                }
              }}
            />
            <PasswordField
              label={copy.auth.common.confirmPasswordLabel}
              error={errors.confirm}
              autoComplete="new-password"
              value={confirm}
              onChange={(event) => {
                const nextConfirm = event.target.value;
                setConfirm(nextConfirm);
                if (errors.confirm) {
                  const phoneCheck = normalizeIndianPhone(phone);
                  const ownPhone = phoneCheck.ok ? phoneCheck.e164 : null;
                  const passCheck = validatePassword(password, undefined, { phone: ownPhone });
                  const confCheck = validatePassword(password, nextConfirm, { phone: ownPhone });
                  setErrors((prev) => ({
                    ...prev,
                    confirm: passCheck.ok && !confCheck.ok ? passwordErrorMessage(confCheck.reason) : null,
                  }));
                }
              }}
            />
            <SharesSection
              shares={shares}
              onShares={(nextShares) => {
                setShares(nextShares);
                if (errors.shares) {
                  const check = validateShares(nextShares, remaining);
                  setErrors((prev) => ({
                    ...prev,
                    shares: check.ok
                      ? null
                      : check.reason === 'above_remaining'
                        ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(remaining) })
                        : copy.auth.signup.noShares,
                  }));
                }
              }}
              remaining={remaining}
              accepted={accepted}
              onAccepted={(nextAccepted) => {
                setAccepted(nextAccepted);
                if (errors.accepted) {
                  setErrors((prev) => ({ ...prev, accepted: nextAccepted ? null : copy.auth.validation.commitmentRequired }));
                }
              }}
              sharesError={errors.shares}
              acceptedError={errors.accepted}
            />
            <CaptchaBox captcha={captcha} />
            <button
              type="submit"
              className="btn btn--primary btn--block"
              disabled={busy || remaining < 1 || (captcha.enabled && !captcha.token)}
            >
              {copy.auth.signup.submit}
            </button>
          </form>
        )}

        <p className="auth-links">
          <Link to="/login">{copy.auth.signup.toLogin}</Link>
        </p>
        <p className="auth-links auth-links--privacy">
          <Link to="/privacy">{copy.pages.privacyLink}</Link>
        </p>
      </Card>
          </div>
        </div>
    </main>
    <BottomNav />
    </>
  );
}
