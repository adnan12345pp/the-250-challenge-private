import { Link, useLocation } from 'react-router';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { GuestFooter } from '../guest/GuestFooter';
import { ProfileSwitcher } from '../dashboard/ProfileSwitcher';
import { useProfiles } from '../dashboard/useProfiles';
import { AccountCard } from './AccountCard';
import { AddMemberRow } from './ProfileLinks';
import { SettingsProfile } from './SettingsProfile';
import '../dashboard/dashboard.css';
import '../guest/guest.css'; // the footer (About, Privacy, Send feedback) is the guest footer
import './settings.css';

// /settings, top to bottom: the member chooser, then for the chosen member the shares, Edit details and a quiet
// Deactivate / Reactivate; then Add a new member; then Account (Change password, Log out); then the footer links.
export function Settings() {
  const { state, reload, profiles, hasData, selectedId, select } = useProfiles();
  const location = useLocation();
  const handedOver = ((location.state ?? null) as { notice?: unknown } | null)?.notice;
  const initialNotice = typeof handedOver === 'string' ? handedOver : null;
  const back = selectedId ? `/dashboard?p=${encodeURIComponent(selectedId)}` : '/dashboard';

  return (
    <div className="dash-page">
      <header className="settings-header">
        <Link className="settings-header__back" to={back}>
          <span aria-hidden="true">←</span> {copy.settings.back}
        </Link>
        <h1 className="settings-header__title">{copy.settings.title}</h1>
      </header>

      <main className="dash-main">
        {state.status === 'loading' && !hasData && (
          <Card>
            <span className="visually-hidden" role="status">
              {copy.states.loading}
            </span>
            <div className="dash-skeleton">
              <Skeleton variant="line" />
              <Skeleton variant="figure" />
              <Skeleton variant="line" />
            </div>
          </Card>
        )}

        {state.status === 'error' && !hasData && (
          <Card>
            <ErrorState message={copy.states.error} onRetry={reload} />
          </Card>
        )}

        {hasData && selectedId === null && (
          <Notice>
            {copy.auth.incomplete.body} <Link to="/dashboard">{copy.settings.back}</Link>
          </Notice>
        )}

        {hasData && selectedId !== null && (
          <>
            {profiles.length > 1 && <ProfileSwitcher profiles={profiles} selectedId={selectedId} onSelect={select} />}
            <SettingsProfile
              key={selectedId}
              profileId={selectedId}
              initialNotice={initialNotice}
              onProfilesChanged={reload}
            />
          </>
        )}

        {hasData && selectedId !== null && <AddMemberRow profileId={selectedId} profileCount={profiles.length} />}

        <AccountCard />
      </main>
      <GuestFooter />
    </div>
  );
}
