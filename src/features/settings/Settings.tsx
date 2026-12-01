import { Link, useLocation } from 'react-router';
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

// /settings: per-profile settings (edit, add a new member, shares, deactivate / reactivate) and log out.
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
              profileCount={profiles.length}
              initialNotice={initialNotice}
              onProfilesChanged={reload}
            />
          </>
        )}

        <Card className="settings-rows">
          <Link className="settings-row" to="/change-password">
            <span className="settings-row__text">
              <span className="settings-row__title">{copy.settings.changePasswordRow}</span>
              <span className="settings-row__sub">{copy.settings.changePasswordSub}</span>
            </span>
            <span className="settings-row__chevron" aria-hidden="true">
              ›
            </span>
          </Link>
        </Card>

        <div className="settings-logout">
          <LogoutButton />
        </div>
      </main>
    </div>
  );
}
