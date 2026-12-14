import { useState, type FormEvent } from 'react';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { useFormValidation } from '../../lib/formValidation';
import type { AuthErrorKey } from './errors';
import { TextField } from './TextField';
import { useCountdown } from './useCountdown';

const RESEND_SECONDS = 60;

interface OtpStepProps {
  intro: string;
  submitLabel: string;
  // Both callbacks return null on success, or the error key to show.
  onSubmit: (token: string) => Promise<AuthErrorKey | null>;
  onResend: () => Promise<AuthErrorKey | null>;
}

export function OtpStep({ intro, submitLabel, onSubmit, onResend }: OtpStepProps) {
  const [token, setToken] = useState('');
  const [busy, setBusy] = useState(false);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [fieldError, setFieldError] = useState<string | null>(null);
  const { remaining, restart } = useCountdown(RESEND_SECONDS);
  const validation = useFormValidation(Boolean(fieldError));

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    const trimmed = token.trim();
    if (!/^[0-9]{6}$/.test(trimmed)) {
      setFieldError(copy.auth.common.otpInvalid);
      validation.reportInvalid();
      return;
    }
    setFieldError(null);
    validation.resetValidationSummary();
    setErrorKey(null);
    setBusy(true);
    const key = await onSubmit(trimmed);
    setBusy(false);
    if (key) setErrorKey(key);
  }

  async function handleResend() {
    if (busy || remaining > 0) return;
    setBusy(true);
    setErrorKey(null);
    const key = await onResend();
    setBusy(false);
    if (key) setErrorKey(key);
    else restart();
  }

  return (
    <form ref={validation.formRef} className="auth-form" onSubmit={handleSubmit} noValidate>
      <p className="auth-intro">{intro}</p>
      {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
      <TextField
        label={copy.auth.common.otpLabel}
        hint={copy.auth.common.otpHint}
        error={fieldError}
        type="text"
        inputMode="numeric"
        autoComplete="one-time-code"
        maxLength={6}
        value={token}
        onChange={(event) => {
          const nextToken = event.target.value;
          setToken(nextToken);
          if (fieldError && /^[0-9]{6}$/.test(nextToken.trim())) {
            setFieldError(null);
          }
        }}
      />
      <FormValidationNotice visible={validation.showSummary} />
      <button type="submit" className="btn btn--primary btn--block" disabled={busy}>
        {submitLabel}
      </button>
      <button
        type="button"
        className="btn btn--secondary btn--block"
        disabled={busy || remaining > 0}
        onClick={() => void handleResend()}
      >
        {remaining > 0 ? fill(copy.auth.common.resendIn, { seconds: remaining }) : copy.auth.common.resend}
      </button>
    </form>
  );
}
