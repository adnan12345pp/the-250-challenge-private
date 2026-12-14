import { useCallback, useRef, useState, type FormEvent } from 'react';
import { Link, useNavigate } from 'react-router';
import { BackButton } from '../../components/ui/BackButton';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { FormValidationNotice } from '../../components/ui/FormValidationNotice';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { useFormValidation } from '../../lib/formValidation';
import { officePhonesText } from '../../lib/officePhones';
import { formatPhoneDisplay, e164FromAuthPhone } from '../../lib/phone';
import { TextField } from '../auth/TextField';
import { getMyStatus } from '../dashboard/api';
import type { MyStatus } from '../dashboard/status';
import { useProfiles } from '../dashboard/useProfiles';
import { GuestFooter } from '../guest/GuestFooter';
import { useRemote } from '../guest/hooks';
import { updateProfileDetails } from './api';
import { profileErrorText, profileFormChanged, validateProfileForm } from './profileForm';
import '../auth/auth.css';
import '../dashboard/dashboard.css';
import './settings.css';

interface FormProps {
  // null while loading: the same form is shown disabled and faded, so the page keeps its height
  status: MyStatus | null;
  phone: string;
  backTo: string;
}

function EditProfileForm({ status, phone, backTo }: FormProps) {
  const navigate = useNavigate();
  const loading = status === null;
  const [name, setName] = useState(status?.full_name ?? '');
  const [careOf, setCareOf] = useState(status?.care_of ?? '');
  const [nameError, setNameError] = useState<string | null>(null);
  const [careOfError, setCareOfError] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const locked = useRef(false);
  const validation = useFormValidation(Boolean(nameError || careOfError));

  const changed = status ? profileFormChanged(status, { name, careOf }) : false;

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (!status || locked.current) return;
    const check = validateProfileForm({ name, careOf }, status.full_name);
    setNameError(check.ok ? null : check.nameError);
    setCareOfError(check.ok ? null : check.careOfError);
    setError(null);
    if (!check.ok) {
      validation.reportInvalid();
      return;
    }
    if (!changed) return;
    validation.resetValidationSummary();

    locked.current = true;
    setBusy(true);
    const outcome = await updateProfileDetails(status.profile_id, check.name, check.careOf);
    locked.current = false;
    setBusy(false);
    if (outcome.ok) {
      navigate(backTo, { state: { notice: copy.profile.saved } });
    } else {
      setError(profileErrorText(outcome.key));
    }
  }

  return (
    <form ref={validation.formRef} className={loading ? 'auth-form edit-profile is-loading' : 'auth-form edit-profile'} onSubmit={handleSubmit} noValidate aria-busy={loading}>
      <fieldset className="edit-profile__fields" disabled={loading || busy}>
        <TextField
          label={copy.profile.nameLabel}
          error={nameError}
          type="text"
          autoComplete="name"
          value={name}
          onChange={(event) => {
            const nextName = event.target.value;
            setName(nextName);
            if (status && (nameError || careOfError)) {
              const check = validateProfileForm({ name: nextName, careOf }, status.full_name);
              if (nameError) setNameError(check.ok ? null : check.nameError);
              if (careOfError) setCareOfError(check.ok ? null : check.careOfError);
            }
          }}
        />
        <TextField
          label={copy.profile.careOfLabel}
          hint={copy.profile.careOfHint}
          placeholder={copy.auth.signup.careOfPlaceholder}
          error={careOfError}
          type="text"
          autoComplete="off"
          value={careOf}
          onChange={(event) => {
            const nextCareOf = event.target.value;
            setCareOf(nextCareOf);
            if (status && careOfError) {
              const check = validateProfileForm({ name, careOf: nextCareOf }, status.full_name);
              setCareOfError(check.ok ? null : check.careOfError);
            }
          }}
        />
        <TextField
          label={copy.profile.phoneLabel}
          hint={fill(copy.profile.phoneHint, { phone: officePhonesText(copy.auth.contact.officePhones, copy.auth.contact.officeJoiner) })}
          type="text"
          readOnly
          value={phone}
        />
      </fieldset>

      <p className="edit-profile__error" role="alert">
        {error}
      </p>

      <FormValidationNotice visible={validation.showSummary} />
      <button type="submit" className="btn btn--primary btn--block" disabled={loading || busy || !changed}>
        {busy ? copy.profile.saving : copy.profile.save}
      </button>
      <Link className="btn btn--secondary btn--block" to={backTo} aria-disabled={busy}>
        {copy.profile.discard}
      </Link>
    </form>
  );
}

// /settings/profile: the signed-in owner edits name and C/o. The phone number is shown but cannot be changed here.
export function EditProfile() {
  const { auth, state, reload, selectedId } = useProfiles();
  const phone = formatPhoneDisplay(e164FromAuthPhone(auth.user?.phone) ?? '');
  const backTo = selectedId ? `/settings?p=${encodeURIComponent(selectedId)}` : '/settings';

  return (
    <div className="dash-page page-shell">
      <header className="page-header">
        <BackButton to={backTo} label={copy.profile.back} />
        <h1 className="page-header__title">{copy.profile.title}</h1>
      </header>

      <main className="dash-main">
        {state.status === 'loading' && (
          <Card>
            <EditProfileForm status={null} phone={phone} backTo={backTo} />
          </Card>
        )}

        {state.status === 'error' && (
          <Card>
            <ErrorState message={copy.states.error} onRetry={reload} />
          </Card>
        )}

        {state.status === 'ready' && selectedId === null && (
          <Notice>
            {copy.auth.incomplete.body} <Link to="/dashboard">{copy.auth.incomplete.submit}</Link>
          </Notice>
        )}

        {state.status === 'ready' && selectedId !== null && <LoadedForm key={selectedId} profileId={selectedId} phone={phone} backTo={backTo} />}
      </main>
      <GuestFooter />
    </div>
  );
}

function LoadedForm({ profileId, phone, backTo }: { profileId: string; phone: string; backTo: string }) {
  // useRemote reloads whenever the loader changes identity, so it is kept stable per profile
  const load = useCallback(() => getMyStatus(profileId), [profileId]);
  const { state, reload } = useRemote(load);
  return (
    <Card>
      {state.status === 'loading' && <EditProfileForm status={null} phone={phone} backTo={backTo} />}
      {state.status === 'error' && <ErrorState message={copy.states.error} onRetry={reload} />}
      {state.status === 'ready' && <EditProfileForm status={state.data} phone={phone} backTo={backTo} />}
    </Card>
  );
}
