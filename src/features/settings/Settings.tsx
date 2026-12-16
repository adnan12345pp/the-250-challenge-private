import { useState } from 'react';
import { Link, useLocation } from 'react-router';
import trustCommunity from '../../assets/trust-community.webp';
import { BackButton } from '../../components/ui/BackButton';
import { BottomNav } from '../../components/ui/BottomNav';
import { TopNav } from '../../components/ui/TopNav';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { LogoutButton } from '../auth/LogoutButton';
import { GuestFooter } from '../guest/GuestFooter';
import { useProfiles } from '../dashboard/useProfiles';
import { InstallCard } from '../install/InstallCard';
import { AccountRows } from './AccountCard';
import { MemberSelect } from './MemberSelect';
import { AddMemberRow, InstructionsRow, PaymentHistoryRow } from './ProfileLinks';
import { SettingsGroup, SettingsSection } from './SettingsSection';
import { SettingsProfile } from './SettingsProfile';
import '../dashboard/dashboard.css';
import '../guest/guest.css'; // the footer (About, Privacy, Send feedback) is the guest footer
import './settings.css';

// /settings is a grouped list. Top to bottom: Back and the title; MEMBER (a one-row selector when there is more than
// one member, then ONE card for the chosen member: name and shares, Edit details, Deactivate / Reactivate); MORE
// (Payment history, Add a new member, Instructions); the Install app card (when installing is possible); ACCOUNT (Change password,
// then the Log out button); the footer links.
export function Settings() {
  const { state, reload, profiles, hasData, selectedId, select } = useProfiles();
  const location = useLocation();
  const handedOver = ((location.state ?? null) as { notice?: unknown } | null)?.notice;
  const [notice, setNotice] = useState<string | null>(typeof handedOver === 'string' ? handedOver : null);
  const back = selectedId ? `/dashboard?p=${encodeURIComponent(selectedId)}` : '/dashboard';
  const selected = profiles.find((profile) => profile.id === selectedId) ?? null;

  return (
    <>
      <TopNav />
      <div className="dash-page page-shell page-tall">
      <header className="page-header">
        <BackButton to={back} label={copy.settings.back} />
        <h1 className="page-header__title">{copy.settings.title}</h1>
      </header>

      <main className="settings-main">
        {notice && <Notice>{notice}</Notice>}

        {state.status === 'loading' && !hasData && (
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

        {state.status === 'error' && !hasData && (
          <Card>
            <ErrorState message={copy.states.error} onRetry={reload} />
          </Card>
        )}

        {hasData && selectedId === null && (
          <Notice>
            {copy.auth.incomplete.body} <Link to="/dashboard">{copy.auth.incomplete.submit}</Link>
          </Notice>
        )}

        {hasData && selected !== null && (
          <>
            <SettingsSection label={copy.settings.sectionMember}>
              {profiles.length > 1 && (
                <MemberSelect
                  profiles={profiles}
                  selectedId={selected.id}
                  onSelect={(id) => {
                    setNotice(null);
                    select(id);
                  }}
                />
              )}
              <SettingsProfile key={selected.id} profile={selected} onNotice={setNotice} onProfilesChanged={reload} />
              <figure className="card trust-visual trust-visual--desktop-only">
                <img className="trust-visual__img" src={trustCommunity} alt={copy.brand.trustName} decoding="async" />
                <figcaption className="trust-visual__caption">
                  <span className="trust-visual__name">{copy.footer.name}</span>
                </figcaption>
              </figure>
            </SettingsSection>

            <SettingsSection label={copy.settings.sectionMore}>
              <SettingsGroup>
                <PaymentHistoryRow />
                <AddMemberRow profileId={selected.id} profileCount={profiles.length} />
                <InstructionsRow />
              </SettingsGroup>
            </SettingsSection>
          </>
        )}

        {/* drawn with ACCOUNT; the card shows nothing once the app is installed */}
        {(hasData || state.status === 'error') && <InstallCard placement="full" />}

        {/* not while the member list is still loading, so nothing below the loading card moves when it arrives */}
        {(hasData || state.status === 'error') && (
          <SettingsSection label={copy.settings.accountTitle}>
            <SettingsGroup>
              <AccountRows />
            </SettingsGroup>
            <LogoutButton danger />
          </SettingsSection>
        )}
      </main>
      <GuestFooter />
      </div>
      <BottomNav />
    </>
  );
}
