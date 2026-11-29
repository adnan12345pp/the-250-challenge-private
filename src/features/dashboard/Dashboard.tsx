import { Link, useLocation } from 'react-router';
import logo from '../../assets/logo.webp';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { e164FromAuthPhone } from '../../lib/phone';
import { CompleteRegistration } from '../auth/CompleteRegistration';
import { LogoutButton } from '../auth/LogoutButton';
import { GuestFooter } from '../guest/GuestFooter';
import { PublicStatsSection } from '../guest/PublicStatsSection';
import { ProfileSwitcher } from './ProfileSwitcher';
import { ProfileView } from './ProfileView';
import { useProfiles } from './useProfiles';
import '../guest/guest.css'; // the footer (About and Privacy links) is the guest footer
import './dashboard.css';

// /dashboard: the signed-in user's current-month status, one donor profile at a time.
export function Dashboard() {
  const location = useLocation();
  const { auth, state, reload, profiles, selectedId, select } = useProfiles();
  const flash = ((location.state ?? null) as { notice?: unknown } | null)?.notice;

  return (
    <div className="dash-page">
      <header className="dash-header">
        <div className="dash-header__brand">
          <img className="dash-header__logo" src={logo} alt="" />
          <span className="dash-header__name">{copy.brand.headerName}</span>
        </div>
        {selectedId ? (
          <Link className="btn btn--secondary" to={`/settings?p=${encodeURIComponent(selectedId)}`}>
            {copy.dashboard.settingsLink}
          </Link>
        ) : (
          <LogoutButton />
        )}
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
            {profiles.length > 1 && <ProfileSwitcher profiles={profiles} selectedId={selectedId} onSelect={select} />}
            <ProfileView key={selectedId} profileId={selectedId} />
            {/* Below the pay card, so the QR stays high on a phone. Aggregate numbers only (no personal data). */}
            <PublicStatsSection withPaid />
          </>
        )}
      </main>
      <GuestFooter />
    </div>
  );
}
