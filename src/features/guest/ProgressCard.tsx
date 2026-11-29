import { Card } from '../../components/ui/Card';
import { ProgressBar } from '../../components/ui/ProgressBar';
import { copy, fill } from '../../content/copy';
import { formatNumber, percentOf } from '../../lib/format';
import type { PublicStats } from './api';
import './stats.css';

interface ProgressCardProps {
  stats: PublicStats;
  // the donor dashboard also shows the shares paid this month (a second, orange bar)
  withPaid?: boolean;
  // loading placeholder: same markup from sample numbers, text hidden (see stats.css)
  skeleton?: boolean;
}

export function ProgressCard({ stats, withPaid = false, skeleton = false }: ProgressCardProps) {
  const percent = percentOf(stats.shares_taken, stats.max_shares);
  // while loading, room is kept for the paid bar when it will be shown; once loaded it only shows when the server sent it
  const paid = withPaid ? (skeleton ? (stats.shares_paid ?? 0) : stats.shares_paid) : null;
  return (
    <Card aria-labelledby={skeleton ? undefined : 'progress-title'} className={skeleton ? 'is-skeleton' : undefined}>
      <h2 id="progress-title" className="card__title" aria-hidden={skeleton ? true : undefined}>
        {copy.progress.title}
      </h2>
      <p className="progress-card__taken">
        {fill(copy.progress.taken, {
          taken: formatNumber(stats.shares_taken),
          max: formatNumber(stats.max_shares),
          percent,
        })}
      </p>
      <ProgressBar value={skeleton ? 0 : stats.shares_taken} max={stats.max_shares} label={copy.progress.aria} />
      {paid !== null && (
        <>
          <p className="progress-card__paid">
            {fill(copy.progress.paid, {
              paid: formatNumber(paid),
              max: formatNumber(stats.max_shares),
              percent: percentOf(paid, stats.max_shares),
            })}
          </p>
          <ProgressBar value={skeleton ? 0 : paid} max={stats.max_shares} label={copy.progress.paidAria} tone="paid" />
        </>
      )}
      <p className="progress-card__participants">
        {fill(copy.progress.participants, { count: formatNumber(stats.total_participants) })}
      </p>
    </Card>
  );
}
