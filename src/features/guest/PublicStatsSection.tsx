import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { copy } from '../../content/copy';
import type { PublicStats } from './api';
import { usePublicStats } from './hooks';
import { ProgressCard } from './ProgressCard';
import { StatCards } from './StatCards';

// Sample numbers for the loading placeholder: the widest values, so no line wraps more than a real one can.
const SKELETON_STATS: PublicStats = {
  trust_name: '',
  target_monthly_amount: 0,
  max_shares: 4000,
  shares_taken: 4000,
  shares_remaining: 4000,
  total_participants: 4000,
  shares_paid: 4000,
};

// Loading placeholder with the same structure as the loaded stats (see stats.css), so nothing moves when they arrive.
export function StatsSkeleton({ withPaid = false }: { withPaid?: boolean }) {
  return (
    <>
      <span className="visually-hidden" role="status">
        {copy.states.loading}
      </span>
      <StatCards stats={SKELETON_STATS} skeleton />
      <ProgressCard stats={SKELETON_STATS} withPaid={withPaid} skeleton />
    </>
  );
}

// Campaign target, shares remaining and progress, from the public stats RPC (aggregate numbers only), drawn from a
// stats result the caller owns. The donor dashboard owns it (one fetch that survives a profile switch) and places the
// view between the status card and the pay card; `withPaid` also shows the shares paid this month.
export function PublicStatsView({ stats, withPaid = false }: { stats: ReturnType<typeof usePublicStats>; withPaid?: boolean }) {
  if (stats.state.status === 'loading') return <StatsSkeleton withPaid={withPaid} />;

  if (stats.state.status === 'error') {
    return (
      <Card>
        <ErrorState message={copy.states.error} onRetry={stats.reload} />
      </Card>
    );
  }

  return (
    <>
      <StatCards stats={stats.state.data} />
      <ProgressCard stats={stats.state.data} withPaid={withPaid} />
    </>
  );
}

// The guest home page: fetches its own stats, no paid bar.
export function PublicStatsSection({ withPaid = false }: { withPaid?: boolean }) {
  const stats = usePublicStats();
  return <PublicStatsView stats={stats} withPaid={withPaid} />;
}
