import { useRef, useState, type FormEvent } from 'react';
import { ErrorState } from '../../components/ui/ErrorState';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { useFormValidation } from '../../lib/formValidation';
import { formatPhoneDisplay } from '../../lib/phone';
import { getPublicStats } from '../guest/api';
import { usePublicStats } from '../guest/hooks';
import { registerProfileSafely } from './api';
import type { AuthErrorKey } from './errors';
import { SharesSection } from './SharesSection';
import { TextField } from './TextField';
import { validateCareOf, validateFullName, validateShares } from './validation';
import './auth.css';

interface CompleteRegistrationProps {
  phone: string | null; // the account phone (+91...), shown read-only and used for the profile
  onDone: () => void;
}

// Minimal form for a signed-in account that has no donor profile yet.
export function CompleteRegistration({ phone, onDone }: CompleteRegistrationProps) {
  const stats = usePublicStats();
  const [name, setName] = useState('');
  const [careOf, setCareOf] = useState('');
  const [shares, setShares] = useState(1);
  const [accepted, setAccepted] = useState(false);
  const [nameError, setNameError] = useState<string | null>(null);
  const [careOfError, setCareOfError] = useState<string | null>(null);
  const [sharesError, setSharesError] = useState<string | null>(null);
  const [acceptedError, setAcceptedError] = useState<string | null>(null);
  const [errorKey, setErrorKey] = useState<AuthErrorKey | null>(null);
  const [capacityHit, setCapacityHit] = useState(false);
  const [busy, setBusy] = useState(false);
  const attempted = useRef(false);
  const validation = useFormValidation(Boolean(nameError || careOfError || sharesError || acceptedError));

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (busy || stats.state.status !== 'ready') return;

    const nameCheck = validateFullName(name);
    const careOfCheck = validateCareOf(careOf);
    const sharesCheck = validateShares(shares, stats.state.data.shares_remaining);

    setNameError(
      nameCheck.ok
        ? null
        : nameCheck.reason === 'too_short'
          ? copy.auth.validation.nameTooShort
          : copy.auth.validation.nameTooLong,
    );
    setCareOfError(careOfCheck.ok ? null : copy.auth.validation.careOfTooLong);
    setSharesError(
      sharesCheck.ok
        ? null
        : sharesCheck.reason === 'above_remaining'
          ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(stats.state.data.shares_remaining) })
          : copy.auth.signup.noShares,
    );
    setAcceptedError(accepted ? null : copy.auth.validation.commitmentRequired);
    setErrorKey(null);
    setCapacityHit(false);
    if (!nameCheck.ok || !careOfCheck.ok || !sharesCheck.ok || !accepted) {
      validation.reportInvalid();
      return;
    }
    validation.resetValidationSummary();

    setBusy(true);

    // Re-check capacity right before saving.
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
      setSharesError(
        fresh.reason === 'above_remaining'
          ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(remaining) })
          : copy.auth.signup.noShares,
      );
      validation.reportInvalid();
      stats.reload();
      return;
    }

    const outcome = await registerProfileSafely(
      { fullName: nameCheck.value, careOf: careOfCheck.value, phone, shares },
      attempted.current,
    );
    attempted.current = true;
    setBusy(false);

    if (outcome.ok) {
      onDone();
    } else if (outcome.kind === 'capacity') {
      setCapacityHit(true);
      stats.reload();
    } else {
      setErrorKey(outcome.kind); // 'maxProfiles' | 'loginInactive' | 'duplicateMember' | 'network' | 'generic'
    }
  }

  if (stats.state.status === 'loading') {
    return (
      <div className="auth-form">
        <span className="visually-hidden" role="status">
          {copy.states.loading}
        </span>
        <Skeleton variant="control" />
        <Skeleton variant="control" />
      </div>
    );
  }

  if (stats.state.status === 'error') {
    return <ErrorState message={copy.states.error} onRetry={stats.reload} />;
  }

  const remaining = stats.state.data.shares_remaining;

  return (
    <form ref={validation.formRef} className="auth-form" onSubmit={handleSubmit} noValidate>
      {errorKey && <Notice tone="error">{copy.auth.errors[errorKey]}</Notice>}
      {capacityHit && <Notice tone="error">{copy.auth.incomplete.capacityBody}</Notice>}
      {remaining < 1 && <Notice>{copy.auth.signup.noShares}</Notice>}
      {phone && (
        <TextField
          label={copy.auth.incomplete.phoneLabel}
          type="text"
          readOnly
          value={formatPhoneDisplay(phone)}
        />
      )}
      <TextField
        label={copy.auth.signup.nameLabel}
        error={nameError}
        type="text"
        autoComplete="name"
        value={name}
        onChange={(event) => {
          const nextName = event.target.value;
          setName(nextName);
          if (nameError) {
            const check = validateFullName(nextName);
            setNameError(check.ok ? null : check.reason === 'too_short' ? copy.auth.validation.nameTooShort : copy.auth.validation.nameTooLong);
          }
        }}
      />
      <TextField
        label={copy.auth.signup.careOfLabel}
        hint={copy.auth.signup.careOfHint}
        placeholder={copy.auth.signup.careOfPlaceholder}
        error={careOfError}
        type="text"
        autoComplete="off"
        value={careOf}
        onChange={(event) => {
          const nextCareOf = event.target.value;
          setCareOf(nextCareOf);
          if (careOfError) {
            const check = validateCareOf(nextCareOf);
            setCareOfError(check.ok ? null : copy.auth.validation.careOfTooLong);
          }
        }}
      />
      <SharesSection
        shares={shares}
        onShares={(nextShares) => {
          setShares(nextShares);
          if (sharesError) {
            const check = validateShares(nextShares, remaining);
            setSharesError(
              check.ok
                ? null
                : check.reason === 'above_remaining'
                  ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(remaining) })
                  : copy.auth.signup.noShares,
            );
          }
        }}
        remaining={remaining}
        accepted={accepted}
        onAccepted={(nextAccepted) => {
          setAccepted(nextAccepted);
          if (acceptedError) setAcceptedError(nextAccepted ? null : copy.auth.validation.commitmentRequired);
        }}
        sharesError={sharesError}
        acceptedError={acceptedError}
      />
      <FormValidationNotice visible={validation.showSummary} />
      <button type="submit" className="btn btn--primary btn--block" disabled={busy || remaining < 1}>
        {copy.auth.incomplete.submit}
      </button>
    </form>
  );
}
