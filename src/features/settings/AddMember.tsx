import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Link, useNavigate } from 'react-router';
import { BackButton } from '../../components/ui/BackButton';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { useFormValidation } from '../../lib/formValidation';
import { e164FromAuthPhone } from '../../lib/phone';
import { registerDonorProfile } from '../auth/api';
import { SharesSection } from '../auth/SharesSection';
import { TextField } from '../auth/TextField';
import { validateCareOf, validateFullName, validateShares } from '../auth/validation';
import { listMyProfiles } from '../dashboard/api';
import { useProfiles } from '../dashboard/useProfiles';
import { getPublicStats } from '../guest/api';
import { GuestFooter } from '../guest/GuestFooter';
import { usePublicStats } from '../guest/hooks';
import { canAddProfile, defaultCareOf, profileLimitText } from './profiles';
import '../auth/auth.css';
import '../dashboard/dashboard.css';
import './settings.css';

interface FormProps {
  // shares still free in the campaign; null while loading (the form is shown disabled, same height)
  remaining: number | null;
  reloadStats: () => void;
  profileCount: number;
  userId: string;
  phone: string | null;
  backTo: string;
  // suggested "care of": the name of the primary account holder ('' until the profile list has loaded)
  suggestedCareOf: string;
}

function AddMemberForm({ remaining, reloadStats, profileCount, userId, phone, backTo, suggestedCareOf }: FormProps) {
  const navigate = useNavigate();
  const loading = remaining === null;
  const [name, setName] = useState('');
  const [careOf, setCareOf] = useState('');
  // The form is on screen (disabled) before the profile list arrives. The suggestion is filled in when it does,
  // but never over something the donor has typed or cleared.
  const careOfTouched = useRef(false);
  useEffect(() => {
    if (!careOfTouched.current && suggestedCareOf !== '') setCareOf(suggestedCareOf);
  }, [suggestedCareOf]);
  const [shares, setShares] = useState(1);
  const [accepted, setAccepted] = useState(false);
  const [nameError, setNameError] = useState<string | null>(null);
  const [careOfError, setCareOfError] = useState<string | null>(null);
  const [sharesError, setSharesError] = useState<string | null>(null);
  const [acceptedError, setAcceptedError] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const locked = useRef(false);
  const validation = useFormValidation(Boolean(nameError || careOfError || sharesError || acceptedError));

  const available = remaining ?? 1;

  async function finish() {
    // go to the new profile: the newest one on this login
    try {
      const list = await listMyProfiles(userId);
      const newest = list[list.length - 1];
      navigate(newest ? `/dashboard?p=${encodeURIComponent(newest.id)}` : '/dashboard');
    } catch {
      navigate('/dashboard');
    }
  }

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (loading || locked.current) return;

    const nameCheck = validateFullName(name);
    const careOfCheck = validateCareOf(careOf);
    const sharesCheck = validateShares(shares, available);
    setNameError(
      nameCheck.ok ? null : nameCheck.reason === 'too_short' ? copy.auth.validation.nameTooShort : copy.auth.validation.nameTooLong,
    );
    setCareOfError(careOfCheck.ok ? null : copy.auth.validation.careOfTooLong);
    setSharesError(
      sharesCheck.ok
        ? null
        : sharesCheck.reason === 'above_remaining'
          ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(available) })
          : copy.auth.signup.noShares,
    );
    setAcceptedError(accepted ? null : copy.auth.validation.commitmentRequired);
    setError(null);
    if (!nameCheck.ok || !careOfCheck.ok || !sharesCheck.ok || !accepted) {
      validation.reportInvalid();
      return;
    }
    validation.resetValidationSummary();

    locked.current = true;
    setBusy(true);

    // Re-check capacity right before saving.
    try {
      const fresh = (await getPublicStats()).shares_remaining;
      const again = validateShares(shares, fresh);
      if (!again.ok) {
        setSharesError(
          again.reason === 'above_remaining'
            ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(fresh) })
            : copy.auth.signup.noShares,
        );
        reloadStats();
        validation.reportInvalid();
        locked.current = false;
        setBusy(false);
        return;
      }
    } catch {
      setError(copy.addMember.errors.generic);
      locked.current = false;
      setBusy(false);
      return;
    }

    const outcome = await registerDonorProfile({ fullName: nameCheck.value, careOf: careOfCheck.value, phone, shares });

    if (outcome.ok) {
      await finish();
      return;
    }

    if (outcome.kind === 'network') {
      // The request may have succeeded before the connection dropped: look before offering a retry,
      // so a retry can never create a duplicate profile.
      try {
        const list = await listMyProfiles(userId);
        if (list.length > profileCount) {
          await finish();
          return;
        }
      } catch {
        // fall through to the network message
      }
      setError(copy.addMember.errors.network);
    } else if (outcome.kind === 'capacity') {
      setError(copy.addMember.capacity);
      reloadStats();
    } else if (outcome.kind === 'maxProfiles') {
      setError(profileLimitText());
    } else if (outcome.kind === 'loginInactive') {
      setError(copy.auth.errors.loginInactive);
    } else if (outcome.kind === 'duplicateMember') {
      setError(copy.auth.errors.duplicateMember);
    } else {
      setError(copy.addMember.errors.generic);
    }
    locked.current = false;
    setBusy(false);
  }

  return (
    <form ref={validation.formRef} className={loading ? 'auth-form is-loading' : 'auth-form'} onSubmit={handleSubmit} noValidate aria-busy={loading}>
      <p className="add-member__intro">{copy.addMember.intro}</p>
      <fieldset className="edit-profile__fields" disabled={loading || busy}>
        <TextField
          label={copy.auth.signup.nameLabel}
          error={nameError}
          type="text"
          autoComplete="off"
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
            careOfTouched.current = true;
            setCareOf(nextCareOf);
            if (careOfError) {
              const check = validateCareOf(nextCareOf);
              setCareOfError(check.ok ? null : copy.auth.validation.careOfTooLong);
            }
          }}
        />
        <SharesSection
          shares={Math.min(shares, available)}
          onShares={(nextShares) => {
            setShares(nextShares);
            if (sharesError) {
              const check = validateShares(nextShares, available);
              setSharesError(
                check.ok
                  ? null
                  : check.reason === 'above_remaining'
                    ? fill(copy.auth.signup.tooManyShares, { max: formatNumber(available) })
                    : copy.auth.signup.noShares,
              );
            }
          }}
          remaining={available}
          accepted={accepted}
          onAccepted={(nextAccepted) => {
            setAccepted(nextAccepted);
            if (acceptedError) setAcceptedError(nextAccepted ? null : copy.auth.validation.commitmentRequired);
          }}
          sharesError={sharesError}
          acceptedError={acceptedError}
        />
      </fieldset>

      <p className="edit-profile__error" role="alert">
        {error}
      </p>

      <FormValidationNotice visible={validation.showSummary} />
      <button type="submit" className="btn btn--primary btn--block" disabled={loading || busy || available < 1}>
        {busy ? copy.addMember.submitting : copy.addMember.submit}
      </button>
      <Link className="btn btn--secondary btn--block" to={backTo}>
        {copy.profile.discard}
      </Link>
    </form>
  );
}

// /settings/add-member: another donor profile on the same login. The limit of 10 is enforced by the database;
// this screen shows it first, and again if the database refuses.
export function AddMember() {
  const { auth, state, reload, profiles, selectedId } = useProfiles();
  const stats = usePublicStats();
  const backTo = selectedId ? `/settings?p=${encodeURIComponent(selectedId)}` : '/settings';
  const phone = e164FromAuthPhone(auth.user?.phone);

  const remaining = stats.state.status === 'ready' ? stats.state.data.shares_remaining : null;
  const atLimit = state.status === 'ready' && !canAddProfile(profiles.length);
  const noShares = state.status === 'ready' && remaining === 0;

  return (
    <div className="dash-page page-shell">
      <header className="page-header">
        <BackButton to={backTo} label={copy.addMember.back} />
        <h1 className="page-header__title">{copy.addMember.title}</h1>
      </header>

      <main className="dash-main">
        {(state.status === 'error' || stats.state.status === 'error') && (
          <Card>
            <ErrorState
              message={copy.states.error}
              onRetry={() => {
                reload();
                stats.reload();
              }}
            />
          </Card>
        )}

        {atLimit && <Notice title={copy.settings.addRow}>{profileLimitText()}</Notice>}
        {!atLimit && noShares && <Notice title={copy.settings.addRow}>{copy.auth.signup.noShares}</Notice>}

        {state.status !== 'error' && stats.state.status !== 'error' && !atLimit && !noShares && (
          <Card>
            <AddMemberForm
              remaining={state.status === 'ready' ? remaining : null}
              reloadStats={stats.reload}
              profileCount={profiles.length}
              userId={auth.user?.id ?? ''}
              phone={phone}
              backTo={backTo}
              suggestedCareOf={state.status === 'ready' ? defaultCareOf(profiles) : ''}
            />
          </Card>
        )}
      </main>
      <GuestFooter />
    </div>
  );
}
