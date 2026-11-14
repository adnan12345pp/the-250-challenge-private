import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { CampaignCard } from './CampaignCard';
import { ContributeCard } from './ContributeCard';
import { GuestFooter } from './GuestFooter';
import { GuestHeader } from './GuestHeader';
import { useGuestUpi, usePublicStats } from './hooks';
import { MonthlyDonorCard } from './MonthlyDonorCard';
import { ProgressCard } from './ProgressCard';
import { StatCards } from './StatCards';
import './guest.css';

export function GuestDashboard() {
  const stats = usePublicStats();
  const upi = useGuestUpi();

  return (
    <div className="guest-page">
      <GuestHeader />
      <main className="guest-main">
        <CampaignCard />

        {stats.state.status === 'loading' && (
          <Card>
            <span className="visually-hidden" role="status">
              {copy.states.loading}
            </span>
            <div className="guest-skeleton">
              <Skeleton variant="line" />
              <Skeleton variant="figure" />
              <Skeleton variant="line" />
            </div>
          </Card>
        )}

        {stats.state.status === 'error' && (
          <Card>
            <ErrorState message={copy.states.error} onRetry={stats.reload} />
          </Card>
        )}

        {stats.state.status === 'ready' && (
          <>
            <StatCards stats={stats.state.data} />
            <ProgressCard stats={stats.state.data} />
          </>
        )}

        <ContributeCard upi={upi.state} onRetryUpi={upi.reload} />
        <MonthlyDonorCard />
      </main>
      <GuestFooter />
    </div>
  );
}
