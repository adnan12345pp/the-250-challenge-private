import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import type { PublicStats } from './api';
import './stats.css';

// Campaign target and shares remaining. With `skeleton` the same markup is drawn from sample numbers with the text
// hidden (see stats.css), so the loading placeholder is exactly as tall as the loaded tiles.
export function StatCards({ stats, skeleton = false }: { stats: PublicStats; skeleton?: boolean }) {
  return (
    <div className={skeleton ? 'stat-grid is-skeleton' : 'stat-grid'} aria-hidden={skeleton ? true : undefined}>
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
