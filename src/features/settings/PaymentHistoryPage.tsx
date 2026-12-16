import { useSearchParams } from 'react-router';
import trustCommunity from '../../assets/trust-community.webp';
import { BackButton } from '../../components/ui/BackButton';
import { BottomNav } from '../../components/ui/BottomNav';
import { ErrorState } from '../../components/ui/ErrorState';
import { CheckIcon } from '../../components/ui/icons';
import { TopNav } from '../../components/ui/TopNav';
import { copy } from '../../content/copy';
import { formatRupees } from '../../lib/format';
import { formatCycleLabel } from '../dashboard/status';
import { useProfiles } from '../dashboard/useProfiles';
import { GuestFooter } from '../guest/GuestFooter';
import {
  entryDetail,
  entryMember,
  monthChoices,
  parseMemberChoice,
  parseMonthChoice,
  sharedNames,
  type HistoryEntry,
  type HistoryStatus,
} from './paymentHistory';
import { memberOptionLabel } from './profiles';
import { SettingsGroup, SettingsSection } from './SettingsSection';
import { usePaymentHistory } from './usePaymentHistory';
import '../dashboard/dashboard.css';
import '../guest/guest.css'; // the footer (About, Privacy, Send feedback) is the guest footer
import './settings.css';

const CHIP: Record<HistoryStatus, string> = {
  PENDING: 'pending',
  VERIFIED: 'verified',
  REJECTED: 'rejected',
  REVERSED: 'notpaid',
};

function Entry({ entry, member }: { entry: HistoryEntry; member: string }) {
  const detail = entryDetail(entry);
  return (
    <li className="history-row">
      <div className="history-row__line">
        <span className="history-row__month">{formatCycleLabel(entry.cycle_id)}</span>
        <span className="history-row__amount">{formatRupees(entry.amount)}</span>
      </div>
      <div className="history-row__line">
        <span className="history-row__member">{member}</span>
        <span className={`status-chip status-chip--${CHIP[entry.status]} history-row__chip`}>
          {entry.status === 'VERIFIED' && <CheckIcon size={14} />}
          {copy.paymentHistory.status[entry.status]}
        </span>
      </div>
      {detail && <p className="history-row__detail">{detail}</p>}
    </li>
  );
}

// Loading placeholder: three rows with the markup of a verified entry, so the card has its height when they arrive.
function SkeletonRows() {
  return (
    <SettingsGroup>
      <ul className="history-list" aria-hidden="true">
        {[0, 1, 2].map((i) => (
          <li key={i} className="history-row history-row--ghost">
            <div className="history-row__line">
              <span className="history-row__month">November 2026</span>
              <span className="history-row__amount">₹250</span>
            </div>
            <div className="history-row__line">
              <span className="history-row__member">November 2026</span>
              <span className="status-chip history-row__chip">
                <CheckIcon size={14} />
                {copy.paymentHistory.status.VERIFIED}
              </span>
            </div>
            <p className="history-row__detail">Verified on 2 Dec 2026</p>
          </li>
        ))}
      </ul>
    </SettingsGroup>
  );
}

// /settings/history: the donor's own payment reports, every member of the login, newest first. Information only:
// there are no actions here, and no transaction ID or reference is shown.
export function PaymentHistoryPage() {
  const { profiles, hasData, state: profileState, reload: reloadProfiles } = useProfiles();
  const [params, setParams] = useSearchParams();
  const month = parseMonthChoice(params.get('month'));
  const member = parseMemberChoice(params.get('member'), profiles);
  const history = usePaymentHistory(member, month);
  const text = copy.paymentHistory;

  function choose(next: { month?: string; member?: string }) {
    const query = new URLSearchParams();
    // another member may have no entry in the month shown: start from all months again
    const monthValue = next.member !== undefined ? '' : (next.month ?? month ?? '');
    const memberValue = next.member ?? member ?? '';
    if (monthValue) query.set('month', monthValue);
    if (memberValue) query.set('member', memberValue);
    setParams(query, { replace: true });
  }

  const failed = history.failed || (profileState.status === 'error' && !hasData);
  const shown = history.data ?? history.lastData;
  const filtered = month !== null || member !== null;
  // nothing at all yet: no choosers, just the kind words
  const nothingYet = history.data !== null && history.data.total === 0 && !filtered;
  const shared = sharedNames(profiles);

  function retry() {
    if (profileState.status === 'error') reloadProfiles();
    history.retry();
  }

  return (
    <>
      <TopNav />
      <div className="dash-page page-shell page-tall">
        <header className="page-header">
          <BackButton to="/settings" label={text.back} />
          <h1 className="page-header__title">{text.title}</h1>
        </header>

        <main className="settings-main">
          <div className="settings-col">
            {!nothingYet && !(failed && shown === null) && (
              <SettingsSection label={text.show}>
                {shown === null || !hasData ? (
                  <div className="pill-chooser" aria-hidden="true">
                    <span className="pill-chooser__btn ghost-text">{text.allMonths}</span>
                  </div>
                ) : (
                  <div className="pill-chooser" role="group" aria-label={text.monthLabel}>
                    <button
                      type="button"
                      className={`pill-chooser__btn${month === null ? ' is-active' : ''}`}
                      aria-pressed={month === null}
                      onClick={() => choose({ month: '' })}
                    >
                      {text.allMonths}
                    </button>
                    {monthChoices(shown.months, month).map((value) => (
                      <button
                        key={value}
                        type="button"
                        className={`pill-chooser__btn${month === value ? ' is-active' : ''}`}
                        aria-pressed={month === value}
                        onClick={() => choose({ month: value })}
                      >
                        {formatCycleLabel(value)}
                      </button>
                    ))}
                  </div>
                )}

                {profiles.length > 1 && (
                  <div className="pill-chooser" role="group" aria-label={text.memberLabel}>
                    <button
                      type="button"
                      className={`pill-chooser__btn${member === null ? ' is-active' : ''}`}
                      aria-pressed={member === null}
                      onClick={() => choose({ member: '' })}
                    >
                      {text.allMembers}
                    </button>
                    {profiles.map((profile) => (
                      <button
                        key={profile.id}
                        type="button"
                        className={`pill-chooser__btn${member === profile.id ? ' is-active' : ''}`}
                        aria-pressed={member === profile.id}
                        onClick={() => choose({ member: profile.id })}
                      >
                        {memberOptionLabel(profile)}
                      </button>
                    ))}
                  </div>
                )}
              </SettingsSection>
            )}

            <figure className="card trust-visual trust-visual--desktop-only">
              <img className="trust-visual__img" src={trustCommunity} alt={copy.brand.trustName} decoding="async" />
              <figcaption className="trust-visual__caption">
                <span className="trust-visual__name">{copy.footer.name}</span>
              </figcaption>
            </figure>
          </div>

          <div className="settings-col">
            <SettingsSection label={text.listLabel}>
              {failed ? (
                <SettingsGroup>
                  <div className="settings-block">
                    <ErrorState message={copy.states.error} onRetry={retry} />
                  </div>
                </SettingsGroup>
              ) : history.data === null || !hasData ? (
                <>
                  <span className="visually-hidden" role="status">
                    {copy.states.loading}
                  </span>
                  <SkeletonRows />
                </>
              ) : history.data.items.length === 0 ? (
                <SettingsGroup>
                  <p className="settings-block history-empty">{filtered ? text.emptyChoice : text.empty}</p>
                </SettingsGroup>
              ) : (
                <>
                  <SettingsGroup>
                    <ul className="history-list">
                      {history.data.items.map((entry) => (
                        <Entry key={entry.claim_id} entry={entry} member={entryMember(entry, shared)} />
                      ))}
                    </ul>
                  </SettingsGroup>
                  {history.data.items.length < history.data.total && (
                    <button type="button" className="btn btn--secondary btn--block" disabled={history.more === 'loading'} onClick={history.loadMore}>
                      {history.more === 'loading' ? copy.states.loading : text.more}
                    </button>
                  )}
                  {history.more === 'error' && (
                    <p className="history-more-error" role="alert">
                      {text.moreError}
                    </p>
                  )}
                </>
              )}
            </SettingsSection>
          </div>
        </main>
        <GuestFooter />
      </div>
      <BottomNav />
    </>
  );
}
