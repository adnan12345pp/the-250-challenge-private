import { Link, useLocation } from 'react-router';
import logo from '../../assets/logo.webp';
import { BottomNav } from '../../components/ui/BottomNav';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { GearIcon } from '../../components/ui/icons';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { e164FromAuthPhone } from '../../lib/phone';
import { CompleteRegistration } from '../auth/CompleteRegistration';
import { LogoutButton } from '../auth/LogoutButton';
import { GuestFooter } from '../guest/GuestFooter';
import { usePublicStats } from '../guest/hooks';
import { PublicStatsView } from '../guest/PublicStatsSection';
import { ProfileSwitcher } from './ProfileSwitcher';
import { ProfileView } from './ProfileView';
import type { ProfileSummary } from './status';
import { useProfiles } from './useProfiles';
import '../guest/guest.css'; // the footer (About and Privacy links) is the guest footer
import './dashboard.css';

// /dashboard: the signed-in user's current-month status, one donor profile at a time.
export function Dashboard() {
  const location = useLocation();
  const { auth, state, reload, profiles, selectedId, select } = useProfiles();
  const flash = ((location.state ?? null) as { notice?: unknown } | null)?.notice;

  return (
    <>
      <div className="dash-page page-shell page-tall">
      <header className="dash-header">
        <div className="dash-header__brand">
          <img className="dash-header__logo" src={logo} alt="" />
          <span className="dash-header__name">{copy.brand.headerName}</span>
        </div>
        <nav className="desktop-nav" aria-label="Primary navigation">
          <Link className="desktop-nav__link" to="/dashboard">
            Home
          </Link>
          <Link className="desktop-nav__link" to="/settings/history">
            History
          </Link>
          <Link className="desktop-nav__link" to="/settings">
            Members
          </Link>
          <Link className="desktop-nav__link" to="/instructions">
            Guide
          </Link>
        </nav>
        {selectedId ? (
          <Link className="btn btn--secondary dash-header__settings" to={`/settings?p=${encodeURIComponent(selectedId)}`}>
            <GearIcon />
            <span>{copy.dashboard.settingsLink}</span>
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
          <DonorView profiles={profiles} selectedId={selectedId} select={select} />
        )}
      </main>
      <GuestFooter />
      </div>
      <BottomNav />
    </>
  );
}

// Order (as in docs/design/user-dashboard.png): profile chooser, status card, campaign stats, pay card. The stats are
// fetched here, once, so a profile switch (which remounts ProfileView) does not refetch or flash a skeleton.
// Aggregate numbers only (no personal data).
function DonorView({
  profiles,
  selectedId,
  select,
}: {
  profiles: readonly ProfileSummary[];
  selectedId: string;
  select: (id: string) => void;
}) {
  const stats = usePublicStats();
  return (
    <>
      {profiles.length > 1 && <ProfileSwitcher profiles={profiles} selectedId={selectedId} onSelect={select} />}
      <ProfileView key={selectedId} profileId={selectedId} between={<PublicStatsView stats={stats} withPaid />} />
    </>
  );
}
