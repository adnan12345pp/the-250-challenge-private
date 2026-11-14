import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import type { PublicStats } from './api';

export function StatCards({ stats }: { stats: PublicStats }) {
  return (
    <div className="stat-grid">
      <section className="card stat">
        <p className="stat__label">{copy.stats.targetLabel}</p>
        <p className="stat__value">{fill(copy.stats.targetValue, { count: formatNumber(stats.max_shares) })}</p>
      </section>
      <section className="card stat">
        <p className="stat__label">{copy.stats.remainingLabel}</p>
        <p className="stat__value">{fill(copy.stats.remainingValue, { count: formatNumber(stats.shares_remaining) })}</p>
      </section>
    </div>
  );
}
