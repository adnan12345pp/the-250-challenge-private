import { useCallback, useState } from 'react';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { getMyStatus } from '../dashboard/api';
import { SHARE_PRICE_RUPEES, formatCycleLabel, type MyStatus } from '../dashboard/status';
import { usePublicStats, useRemote } from '../guest/hooks';
import { ShareCard } from './ShareCard';
import '../dashboard/dashboard.css';
import './settings.css';

// Loading placeholder with the same structure as the real cards, so nothing moves when the data arrives.
// Texts are the real strings, hidden, so they wrap and take the same height.
function SettingsSkeleton() {
  return (
    <>
      <Card className="status-card">
        <span className="visually-hidden" role="status">
          {copy.states.loading}
        </span>
        <div className="status-card__head">
          <div>
            <h2 className="status-card__name ghost-text" aria-hidden="true">
              &nbsp;
            </h2>
            <p className="status-card__sub ghost-text" aria-hidden="true">
              &nbsp;
            </p>
          </div>
          <span className="status-chip ghost-text" aria-hidden="true">
            {copy.settings.active}
          </span>
        </div>
        <p className="settings-summary ghost-text" aria-hidden="true">
          &nbsp;
        </p>
      </Card>
      <Card className="share-card">
        <h2 className="card__title ghost-text" aria-hidden="true">
          {copy.settings.sharesTitle}
        </h2>
        <p className="share-card__hint ghost-text" aria-hidden="true">
          {copy.settings.sharesHint}
        </p>
        <div className="share-card__stepper-skeleton">
          <Skeleton variant="control" />
        </div>
        <p className="auth-amount share-card__amount ghost-text" aria-hidden="true">
          &nbsp;
        </p>
        <p className="share-card__effective ghost-text" aria-hidden="true">
          &nbsp;
        </p>
        <p className="share-card__queued" aria-hidden="true" />
        <p className="share-card__error" aria-hidden="true" />
        <Skeleton variant="control" />
      </Card>
    </>
  );
}

function Summary({ status }: { status: MyStatus }) {
  return (
    <Card className="status-card">
      <div className="status-card__head">
        <div>
          <h2 className="status-card__name">{status.full_name}</h2>
          <p className="status-card__sub">
            {status.care_of ? fill(copy.dashboard.careOf, { name: status.care_of }) : ' '}
          </p>
        </div>
        <span className={`status-chip status-chip--${status.is_active ? 'verified' : 'deactivated'}`}>
          {status.is_active ? copy.settings.active : copy.status.deactivated}
        </span>
      </div>
      <p className="settings-summary">
        {status.shares === null
          ? ' '
          : fill(copy.settings.summaryLine, {
              count: formatNumber(status.shares),
              amount: formatNumber(status.shares * SHARE_PRICE_RUPEES),
            })}
      </p>
    </Card>
  );
}

// Everything on the settings screen for one profile. Keyed by profile id in Settings.
export function SettingsProfile({ profileId }: { profileId: string }) {
  const load = useCallback(() => getMyStatus(profileId), [profileId]);
  const { state, reload } = useRemote(load);
  const stats = usePublicStats();
  const [notice, setNotice] = useState<string | null>(null);

  if (state.status === 'loading') return <SettingsSkeleton />;

  if (state.status === 'error') {
    return (
      <Card>
        <ErrorState message={copy.states.error} onRetry={reload} />
      </Card>
    );
  }

  const status = state.data;
  const remaining = stats.state.status === 'ready' ? stats.state.data.shares_remaining : null;

  return (
    <>
      {notice && <Notice>{notice}</Notice>}
      <Summary status={status} />
      {status.deactivated_from_cycle && status.is_active && (
        <Notice>
          {fill(copy.settings.scheduledDeactivation, { month: formatCycleLabel(status.deactivated_from_cycle) })}
        </Notice>
      )}
      {/* keyed by the saved values so the stepper restarts from the refreshed status */}
      <ShareCard
        key={`${status.shares}-${status.next_shares}`}
        status={status}
        remaining={remaining}
        onRetryStats={stats.reload}
        onStart={() => setNotice(null)}
        onChanged={(text) => {
          setNotice(text);
          reload();
          stats.reload();
        }}
      />
    </>
  );
}
