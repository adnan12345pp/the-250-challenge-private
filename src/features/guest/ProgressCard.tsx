import { Card } from '../../components/ui/Card';
import { ProgressBar } from '../../components/ui/ProgressBar';
import { copy, fill } from '../../content/copy';
import { formatNumber, percentOf } from '../../lib/format';
import type { PublicStats } from './api';

export function ProgressCard({ stats }: { stats: PublicStats }) {
  const percent = percentOf(stats.shares_taken, stats.max_shares);
  return (
    <Card aria-labelledby="progress-title">
      <h2 id="progress-title" className="card__title">
        {copy.progress.title}
      </h2>
      <p className="progress-card__taken">
        {fill(copy.progress.taken, {
          taken: formatNumber(stats.shares_taken),
          max: formatNumber(stats.max_shares),
          percent,
        })}
      </p>
      <ProgressBar value={stats.shares_taken} max={stats.max_shares} label={copy.progress.aria} />
      <p className="progress-card__participants">
        {fill(copy.progress.participants, { count: formatNumber(stats.total_participants) })}
      </p>
    </Card>
  );
}
