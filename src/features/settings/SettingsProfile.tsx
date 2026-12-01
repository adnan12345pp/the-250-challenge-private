import { useCallback, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { getMyStatus } from '../dashboard/api';
import { SHARE_PRICE_RUPEES, type MyStatus } from '../dashboard/status';
import { usePublicStats, useRemote } from '../guest/hooks';
import { scrollToShares, wantsSharesCard } from './anchor';
import { LifecycleCard } from './LifecycleCard';
import { ProfileLinks } from './ProfileLinks';
import { ShareCard } from './ShareCard';
import { canAddProfile, profileCountText, profileLimitText } from './profiles';
import '../dashboard/dashboard.css';
import './settings.css';

// Loading placeholder with the same structure as the real cards, so nothing moves when the data arrives.
// Texts are the real strings, hidden, so they wrap and take the same height.
function SettingsSkeleton({ profileCount }: { profileCount: number }) {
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

      <Card className="settings-rows ghost-text" aria-hidden="true">
        <div className="settings-row">
          <span className="settings-row__text">
            <span className="settings-row__title">{copy.settings.editRow}</span>
            <span className="settings-row__sub">{copy.settings.editRowSub}</span>
          </span>
        </div>
        <div className="settings-row">
          <span className="settings-row__text">
            <span className="settings-row__title">{copy.settings.addRow}</span>
            <span className="settings-row__sub">{canAddProfile(profileCount) ? profileCountText(profileCount) : profileLimitText()}</span>
          </span>
        </div>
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

      <Card className="lifecycle-card">
        <h2 className="card__title ghost-text" aria-hidden="true">
          {copy.lifecycle.title}
        </h2>
        <p className="lifecycle-card__info ghost-text" aria-hidden="true">
          {copy.lifecycle.activeInfo}
        </p>
        <Skeleton variant="control" />
        <p className="lifecycle-card__error" aria-hidden="true" />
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

interface SettingsProfileProps {
  profileId: string;
  // all profiles on this login (they count towards the limit of 10)
  profileCount: number;
  // a notice handed over by another screen (for example "Profile saved.")
  initialNotice: string | null;
  // refresh the profile list (the switcher shows the Deactivated chip)
  onProfilesChanged: () => void;
}

// Everything on the settings screen for one profile. Keyed by profile id in Settings.
export function SettingsProfile({ profileId, profileCount, initialNotice, onProfilesChanged }: SettingsProfileProps) {
  const load = useCallback(() => getMyStatus(profileId), [profileId]);
  const { state, reload } = useRemote(load);
  const stats = usePublicStats();
  const [notice, setNotice] = useState<string | null>(initialNotice);
  const { hash } = useLocation();
  const scrolled = useRef(false);

  // /settings?p=<id>#shares: scroll to the share card ONCE, after the status has loaded and the card is drawn (never
  // again after a save, which redraws the card).
  useEffect(() => {
    if (scrolled.current || state.status !== 'ready' || !wantsSharesCard(hash)) return;
    scrolled.current = scrollToShares();
  }, [state.status, hash]);

  if (state.status === 'loading') return <SettingsSkeleton profileCount={profileCount} />;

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
      <ProfileLinks profileId={profileId} profileCount={profileCount} />
      {/* keyed by the saved values so the stepper restarts from the refreshed status */}
      <ShareCard
        key={`${status.shares}-${status.next_shares}-${status.is_active}`}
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
      <LifecycleCard
        key={`${status.is_active}-${status.deactivated_from_cycle}-${status.payment_status}`}
        status={status}
        onStart={() => setNotice(null)}
        onChanged={(text) => {
          setNotice(text);
          reload();
          stats.reload();
          onProfilesChanged();
        }}
      />
    </>
  );
}
