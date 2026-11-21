import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { LogoutButton } from '../auth/LogoutButton';
import { ProfileSwitcher } from '../dashboard/ProfileSwitcher';
import { useProfiles } from '../dashboard/useProfiles';
import { SettingsProfile } from './SettingsProfile';
import '../dashboard/dashboard.css';
import './settings.css';

// /settings: per-profile settings (this stage: the share stepper) and log out.
export function Settings() {
  const { state, reload, profiles, selectedId, select } = useProfiles();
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
        {state.status === 'loading' && (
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

        {state.status === 'error' && (
          <Card>
            <ErrorState message={copy.states.error} onRetry={reload} />
          </Card>
        )}

        {state.status === 'ready' && selectedId === null && (
          <Notice>
            {copy.auth.incomplete.body} <Link to="/dashboard">{copy.settings.back}</Link>
          </Notice>
        )}

        {state.status === 'ready' && selectedId !== null && (
          <>
            {profiles.length > 1 && <ProfileSwitcher profiles={profiles} selectedId={selectedId} onSelect={select} />}
            <SettingsProfile key={selectedId} profileId={selectedId} />
          </>
        )}

        <div className="settings-logout">
          <LogoutButton />
        </div>
      </main>
    </div>
  );
}
