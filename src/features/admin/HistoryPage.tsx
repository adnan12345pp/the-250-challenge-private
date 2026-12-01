import { useCallback, useState } from 'react';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { getHistory } from './api';
import { ClaimCard } from './ClaimCard';
import { ALL_MONTHS, currentCycleIST, HISTORY_FILTERS, parseHistoryFilter, parseMonthParam, parseProfileParam, resolveMonth, type HistoryRow } from './history';
import { useListParams } from './listParams';
import { Pager } from './Pager';
import { useKeptRemote } from './useKeptRemote';
import './admin.css';

// Same card with placeholder text, so the first load has the height of a real page of history.
const GHOST_ROW: HistoryRow = {
  claim_id: 'ghost',
  profile_id: 'ghost',
  full_name: 'Placeholder Name',
  care_of: null,
  phone_number: '+919876543210',
  payment_ref: 'ABCDEF',
  cycle_id: '2026-11',
  claimed_amount: 500,
  reference_no: '123456789012',
  status: 'PENDING',
  claim_created_at: '2026-11-21T10:10:00+00:00',
  notes: null,
  rejection_reason: null,
  verified_payment_id: null,
  verified_at: null,
  reversal_reason: null,
};

function noop() {
  return undefined;
}

// /admin/history: every payment report of every month; one profile when opened from "View history".
export function HistoryPage() {
  const { params, search, page, text, setText, update } = useListParams();
  const filter = parseHistoryFilter(params.get('status'));
  const profileId = parseProfileParam(params.get('profile'));
  const [flash, setFlash] = useState<string | null>(null);
  const currentCycle = currentCycleIST();
  const month = resolveMonth(params.get('month'), currentCycle, profileId);

  const load = useCallback(() => getHistory({ profileId, month, filter, search, page }), [profileId, month, filter, search, page]);
  const list = useKeptRemote(load);
  const rows = list.data?.rows ?? [];
  const total = list.data?.total ?? 0;
  const busy = list.loading && list.data !== null;

  function handleDone(notice: string | null) {
    setFlash(notice ?? copy.admin.payments.refreshed);
    list.reload();
  }

  return (
    <>
      <h1 className="admin-title">{copy.admin.history.title}</h1>
      <p className="admin-intro">{copy.admin.history.intro}</p>

      {profileId !== null && (
        <Notice>
          <span>
            {rows.length > 0 ? fill(copy.admin.history.oneProfile, { name: rows[0].full_name }) : copy.admin.history.oneProfileNoName}
          </span>{' '}
          <button type="button" className="link-button" onClick={() => update({ profile: null, page: null })}>
            {copy.admin.history.allProfiles}
          </button>
        </Notice>
      )}

      <div className="admin-filters" role="group" aria-label={copy.admin.history.filters.label}>
        {HISTORY_FILTERS.map((value) => (
          <button
            key={value}
            type="button"
            className={value === filter ? 'filter-chip is-active' : 'filter-chip'}
            aria-pressed={value === filter}
            onClick={() => {
              setFlash(null);
              update({ status: value === 'ALL' ? null : value, page: null });
            }}
          >
            {copy.admin.history.filters[value]}
          </button>
        ))}
      </div>

      <div className="admin-search">
        <label className="admin-search__label" htmlFor="admin-search">
          {copy.admin.history.searchLabel}
        </label>
        <input
          id="admin-search"
          className="admin-input"
          type="search"
          inputMode="search"
          autoComplete="off"
          placeholder={copy.admin.history.searchPlaceholder}
          value={text}
          onChange={(event) => setText(event.target.value)}
        />
      </div>

      <div className="admin-search">
        <label className="admin-search__label" htmlFor="admin-month">
          {copy.admin.history.monthLabel}
        </label>
        <input
          id="admin-month"
          className="admin-input"
          type="month"
          value={month ?? ''}
          onChange={(event) => update({ month: parseMonthParam(event.target.value) ?? ALL_MONTHS, page: null })}
        />
        <span className="pay-row__field-note">{copy.admin.history.monthHint}</span>
      </div>

      {flash && <Notice>{flash}</Notice>}

      {list.error && (
        <Card>
          <ErrorState message={copy.states.error} onRetry={list.reload} />
        </Card>
      )}

      {list.data === null && !list.error && (
        <>
          <span className="visually-hidden" role="status">
            {copy.states.loading}
          </span>
          <ul className="admin-list">
            {[0, 1, 2].map((i) => (
              <ClaimCard key={i} ghost row={GHOST_ROW} currentCycle={currentCycle} onDone={noop} />
            ))}
          </ul>
        </>
      )}

      {list.data !== null && rows.length === 0 && !list.error && (
        <Card>
          <p className="admin-intro">{search !== '' ? copy.admin.history.emptySearch : copy.admin.history.empty}</p>
        </Card>
      )}

      {rows.length > 0 && (
        <>
          <ul className={busy ? 'admin-list is-busy' : 'admin-list'} aria-busy={busy}>
            {rows.map((row) => (
              <ClaimCard key={row.claim_id} row={row} currentCycle={currentCycle} onDone={handleDone} />
            ))}
          </ul>
          <Pager page={page} total={total} rowsOnPage={rows.length} onPage={(value) => update({ page: value })} />
        </>
      )}
    </>
  );
}
