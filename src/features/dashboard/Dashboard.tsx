import { useCallback } from 'react';
import { useLocation, useSearchParams } from 'react-router';
import logo from '../../assets/logo.webp';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { e164FromAuthPhone } from '../../lib/phone';
import { CompleteRegistration } from '../auth/CompleteRegistration';
import { LogoutButton } from '../auth/LogoutButton';
import { useAuth } from '../auth/useAuth';
import { useRemote } from '../guest/hooks';
import { listMyProfiles } from './api';
import { ProfileSwitcher } from './ProfileSwitcher';
import { ProfileView } from './ProfileView';
import { pickProfile } from './status';
import './dashboard.css';

// /dashboard: the signed-in user's current-month status, one donor profile at a time.
export function Dashboard() {
  const auth = useAuth();
  const userId = auth.user?.id ?? '';
  const location = useLocation();
  const [params, setParams] = useSearchParams();

  const load = useCallback(() => listMyProfiles(userId), [userId]);
  const { state, reload } = useRemote(load);
  const flash = ((location.state ?? null) as { notice?: unknown } | null)?.notice;

  const profiles = state.status === 'ready' ? state.data : [];
  const selectedId = pickProfile(profiles, params.get('p'));

  return (
    <div className="dash-page">
      <header className="dash-header">
        <div className="dash-header__brand">
          <img className="dash-header__logo" src={logo} alt="" />
          <span className="dash-header__name">{copy.brand.headerName}</span>
        </div>
        <LogoutButton />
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
          <Card>
            <div className="dash-register">
              <Notice title={copy.auth.incomplete.title}>
                {flash === 'capacity' ? copy.auth.incomplete.capacityBody : copy.auth.incomplete.body}
              </Notice>
              <CompleteRegistration phone={e164FromAuthPhone(auth.user?.phone)} onDone={reload} />
            </div>
          </Card>
        )}

        {state.status === 'ready' && selectedId !== null && (
          <>
            {profiles.length > 1 && (
              <ProfileSwitcher
                profiles={profiles}
                selectedId={selectedId}
                onSelect={(id) => setParams({ p: id }, { replace: true })}
              />
            )}
            <ProfileView key={selectedId} profileId={selectedId} />
          </>
        )}
      </main>
    </div>
  );
}
