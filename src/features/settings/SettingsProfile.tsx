import { useCallback, useEffect, useRef } from 'react';
import { useLocation } from 'react-router';
import { ErrorState } from '../../components/ui/ErrorState';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy, fill } from '../../content/copy';
import { getMyStatus } from '../dashboard/api';
import { formatCycleLabel, type ProfileSummary } from '../dashboard/status';
import { usePublicStats, useRemote } from '../guest/hooks';
import { SHARES_ANCHOR, scrollToShares, wantsSharesCard } from './anchor';
import { LifecycleCard } from './LifecycleCard';
import { EditDetailsRow } from './ProfileLinks';
import { SettingsGroup } from './SettingsSection';
import { ShareCard } from './ShareCard';
import '../dashboard/dashboard.css';
import './settings.css';

// The first block of the member's group: the name, the "care of" line and whether the member is active. The loading
// placeholder draws the very same markup from the member list (which is already loaded), so it cannot differ.
function MemberHead({ profile }: { profile: Pick<ProfileSummary, 'full_name' | 'care_of' | 'is_active'> }) {
  return (
    <div className="settings-block member-head">
      <div className="member-head__text">
        <h3 className="member-head__name">{profile.full_name}</h3>
        {profile.care_of && <p className="member-head__sub">{fill(copy.dashboard.careOf, { name: profile.care_of })}</p>}
      </div>
      <span className={`status-chip status-chip--${profile.is_active ? 'verified' : 'deactivated'}`}>
        {profile.is_active ? copy.settings.active : copy.status.deactivated}
      </span>
    </div>
  );
}

// Loading placeholder with the same structure as the real group (name and shares, Edit details, the last row). Texts
// are the real strings, hidden, so they wrap and take the same height. What the list already tells (name, active,
// scheduled deactivation) is drawn for real, so a deactivated member gets the Reactivate row from the start.
function SettingsSkeleton({ profile }: { profile: ProfileSummary }) {
  const scheduled = profile.is_active && profile.deactivated_from_cycle !== null;
  const lastTitle = !profile.is_active
    ? copy.lifecycle.reactivateButton
    : scheduled
      ? copy.lifecycle.cancelScheduled
      : copy.lifecycle.deactivateButton;
  const lastSub = !profile.is_active
    ? copy.lifecycle.inactiveInfo
    : scheduled
      ? fill(copy.lifecycle.scheduledInfo, { month: formatCycleLabel(profile.deactivated_from_cycle ?? '') })
      : null;
  return (
    <>
      <span className="visually-hidden" role="status">
        {copy.states.loading}
      </span>
      <SettingsGroup>
        <MemberHead profile={profile} />
        <div className="settings-block share-block" aria-hidden="true">
          <h3 className="share-block__title ghost-text">{copy.settings.sharesTitle}</h3>
          <p className="share-block__hint ghost-text">{copy.settings.sharesHint}</p>
          <div className="share-block__stepper-skeleton">
            <Skeleton variant="control" />
          </div>
          <p className="share-block__amount ghost-text">&nbsp;</p>
          <p className="share-block__effective ghost-text">&nbsp;</p>
          <p className="share-block__error" />
          <Skeleton variant="control" />
        </div>
        <div className="settings-row ghost-text" aria-hidden="true">
          <span className="settings-row__text">
            <span className="settings-row__title">{copy.settings.editRow}</span>
            <span className="settings-row__sub">{copy.settings.editRowSub}</span>
          </span>
        </div>
        <div className="settings-lifecycle ghost-text" aria-hidden="true">
          <div className="settings-row">
            <span className="settings-row__text">
              <span className="settings-row__title">{lastTitle}</span>
              {lastSub && <span className="settings-row__sub">{lastSub}</span>}
            </span>
          </div>
          <p className="settings-lifecycle__error" />
        </div>
      </SettingsGroup>
    </>
  );
}

interface SettingsProfileProps {
  // the chosen member, as the member list already knows it (drawn while the status loads)
  profile: ProfileSummary;
  // the one notice line of the page (Settings shows it above the sections)
  onNotice: (text: string | null) => void;
  // refresh the member list (the selector marks a deactivated member)
  onProfilesChanged: () => void;
}

// The grouped card of the chosen member: name and shares, Edit details, and the Deactivate / Reactivate row.
// Keyed by profile id in Settings.
export function SettingsProfile({ profile, onNotice, onProfilesChanged }: SettingsProfileProps) {
  const profileId = profile.id;
  const load = useCallback(() => getMyStatus(profileId), [profileId]);
  const { state, reload } = useRemote(load);
  const stats = usePublicStats();
  const { hash } = useLocation();
  const scrolled = useRef(false);

  // /settings?p=<id>#shares: scroll to the member's card ONCE, after the status has loaded and the card is drawn
  // (never again after a save, which redraws the shares block).
  useEffect(() => {
    if (scrolled.current || state.status !== 'ready' || !wantsSharesCard(hash)) return;
    scrolled.current = scrollToShares();
  }, [state.status, hash]);

  if (state.status === 'loading') return <SettingsSkeleton profile={profile} />;

  if (state.status === 'error') {
    return (
      <SettingsGroup>
        <div className="settings-block">
          <ErrorState message={copy.states.error} onRetry={reload} />
        </div>
      </SettingsGroup>
    );
  }

  const status = state.data;
  const remaining = stats.state.status === 'ready' ? stats.state.data.shares_remaining : null;

  return (
    <SettingsGroup id={SHARES_ANCHOR}>
      <MemberHead profile={{ full_name: status.full_name, care_of: status.care_of, is_active: status.is_active }} />
      {/* keyed by the saved values so the stepper restarts from the refreshed status */}
      <ShareCard
        key={`${status.shares}-${status.next_shares}-${status.is_active}`}
        status={status}
        remaining={remaining}
        onRetryStats={stats.reload}
        onStart={() => onNotice(null)}
        onChanged={(text) => {
          onNotice(text);
          reload();
          stats.reload();
        }}
      />
      <EditDetailsRow profileId={profileId} />
      <LifecycleCard
        key={`${status.is_active}-${status.deactivated_from_cycle}-${status.payment_status}`}
        status={status}
        onStart={() => onNotice(null)}
        onChanged={(text) => {
          onNotice(text);
          reload();
          stats.reload();
          onProfilesChanged();
        }}
      />
    </SettingsGroup>
  );
}
