import { useCallback, useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { getEarlierPending, getOverview, getQueue } from './api';
import { BulkBar } from './BulkBar';
import { EARLIER_PENDING_LINK, earlierPendingMessage } from './earlierPending';
import { currentCycleIST } from './history';
import { useListParams } from './listParams';
import { Pager } from './Pager';
import { PaymentCard } from './PaymentCard';
import {
  QUEUE_FILTERS,
  parseFilter,
  pruneSelection,
  selectAllPending,
  toggleSelection,
  type QueueFilter,
  type QueueRow,
  type Selection,
} from './queue';
import { useKeptRemote } from './useKeptRemote';
import './admin.css';

// Same card with placeholder text, so the first load has the height of a real page of payments.
const GHOST_ROW: QueueRow = {
  profile_id: 'ghost',
  full_name: 'Placeholder Name',
  care_of: 'Placeholder',
  phone_number: '+919876543210',
  payment_ref: 'ABCDEF',
  shares: 2,
  expected_amount: 500,
  profile_status: 'ACTIVE',
  payment_status: 'PENDING',
  claim_id: 'ghost',
  claimed_amount: 500,
  reference_no: '123456789012',
  claim_created_at: '2026-11-21T10:10:00+00:00',
  claim_notes: null,
  rejection_reason: null,
  verified_payment_id: null,
  utr_other_claims: 0,
};

function noop() {
  return undefined;
}

const NO_SELECTION: Selection = new Map();

// /admin/payments: the verification queue for this month. Filters, search and page live in the URL.
export function PaymentsPage() {
  const [selection, setSelection] = useState<Selection>(NO_SELECTION);
  const [flash, setFlash] = useState<string | null>(null);
  // a changed filter, search or page clears the bulk selection
  const clearSelection = useCallback(() => setSelection(NO_SELECTION), []);
  const { params, search, page, text, setText, update } = useListParams(clearSelection);
  const filter = parseFilter(params.get('status'));
  const includeInactive = params.get('inactive') === '1';

  const loadQueue = useCallback(() => getQueue({ filter, search, includeInactive, page }), [filter, search, includeInactive, page]);
  const queue = useKeptRemote(loadQueue);
  const overview = useKeptRemote(getOverview);
  // Earlier months' pending claims are not in this queue; say so. The month comes from the database's cycle when known.
  const currentCycle = overview.data?.cycle.id ?? currentCycleIST();
  const loadEarlier = useCallback(() => getEarlierPending(currentCycle), [currentCycle]);
  const earlier = useKeptRemote(loadEarlier);
  const earlierText = earlier.data ? earlierPendingMessage(earlier.data) : null;

  const rows = queue.data?.rows ?? [];
  const total = queue.data?.total ?? 0;
  const live = useMemo(() => pruneSelection(selection, rows), [selection, rows]);

  // a page past the end (rows were handled meanwhile): go back to the first page
  useEffect(() => {
    if (!queue.loading && queue.data !== null && rows.length === 0 && total > 0 && page > 1) update({ page: null });
  }, [queue.loading, queue.data, rows.length, total, page, update]);

  function refresh() {
    queue.reload();
    overview.reload();
    earlier.reload();
  }

  function handleDone(notice: string | null) {
    setFlash(notice ?? copy.admin.payments.refreshed);
    refresh();
  }

  function findUtr(utr: string) {
    setText(utr);
    setFlash(null);
    update({ q: utr, status: 'ALL', page: null });
  }

  function countFor(value: QueueFilter): number | null {
    const totals = overview.data?.totals;
    if (!totals) return null;
    switch (value) {
      case 'PENDING':
        return totals.pending_count;
      case 'VERIFIED':
        return totals.verified_count;
      case 'REJECTED':
        return totals.rejected_count;
      case 'UNPAID':
        return totals.unpaid_count;
      case 'ALL':
        return totals.participants;
    }
  }

  const pending = rows.filter((row) => row.payment_status === 'PENDING');
  const allSelected = pending.length > 0 && pending.every((row) => row.claim_id !== null && live.has(row.claim_id));
  const busy = queue.loading && queue.data !== null;

  return (
    <>
      <h1 className="admin-title">{copy.admin.payments.title}</h1>
      <p className="admin-intro">{copy.admin.payments.intro}</p>

      {earlierText && (
        <Notice tone="error" title={copy.admin.payments.earlierPending.title}>
          <p>{earlierText}</p>
          <p className="earlier-pending__link">
            <Link to={EARLIER_PENDING_LINK}>{copy.admin.payments.earlierPending.open}</Link>
          </p>
        </Notice>
      )}

      <div className="admin-filters" role="group" aria-label={copy.admin.payments.filters.label}>
        {QUEUE_FILTERS.map((value) => {
          const count = countFor(value);
          return (
            <button
              key={value}
              type="button"
              className={value === filter ? 'filter-chip is-active' : 'filter-chip'}
              aria-pressed={value === filter}
              onClick={() => {
                setFlash(null);
                update({ status: value === 'PENDING' ? null : value, page: null });
              }}
            >
              {copy.admin.payments.filters[value]}
              {count !== null && <span className="filter-chip__count">{formatNumber(count)}</span>}
            </button>
          );
        })}
      </div>

      <div className="admin-search">
        <label className="admin-search__label" htmlFor="admin-search">
          {copy.admin.payments.searchLabel}
        </label>
        <input
          id="admin-search"
          className="admin-input"
          type="search"
          inputMode="search"
          autoComplete="off"
          placeholder={copy.admin.payments.searchPlaceholder}
          value={text}
          onChange={(event) => setText(event.target.value)}
        />
      </div>

      <label className="admin-check">
        <input
          type="checkbox"
          checked={includeInactive}
          onChange={(event) => update({ inactive: event.target.checked ? '1' : null, page: null })}
        />
        <span>{copy.admin.payments.includeInactive}</span>
      </label>

      {flash && <Notice>{flash}</Notice>}

      {queue.error && (
        <Card>
          <ErrorState message={copy.states.error} onRetry={queue.reload} />
        </Card>
      )}

      {queue.data === null && !queue.error && (
        <>
          <span className="visually-hidden" role="status">
            {copy.states.loading}
          </span>
          <ul className="admin-list">
            {[0, 1, 2].map((i) => (
              <PaymentCard key={i} ghost row={GHOST_ROW} selected={false} onToggle={noop} onDone={noop} onFindUtr={noop} />
            ))}
          </ul>
        </>
      )}

      {queue.data !== null && rows.length === 0 && !queue.error && (
        <Card>
          <p className="admin-intro">
            {search !== ''
              ? copy.admin.payments.emptySearch
              : filter === 'PENDING'
                ? copy.admin.payments.emptyPending
                : copy.admin.payments.empty}
          </p>
        </Card>
      )}

      {queue.data !== null && rows.length > 0 && (
        <>
          {pending.length > 0 && (
            <label className="admin-check">
              <input
                type="checkbox"
                checked={allSelected}
                onChange={() => setSelection(allSelected ? NO_SELECTION : selectAllPending(rows))}
              />
              <span>{copy.admin.payments.selectAll}</span>
            </label>
          )}

          <ul className={busy ? 'admin-list is-busy' : 'admin-list'} aria-busy={busy}>
            {rows.map((row) => (
              <PaymentCard
                key={row.profile_id}
                row={row}
                selected={row.claim_id !== null && live.has(row.claim_id)}
                onToggle={(r) => setSelection(toggleSelection(live, r))}
                onDone={handleDone}
                onFindUtr={findUtr}
              />
            ))}
          </ul>

          <Pager page={page} total={total} rowsOnPage={rows.length} onPage={(value) => update({ page: value })} />
        </>
      )}

      <BulkBar selection={live} onClear={() => setSelection(NO_SELECTION)} onChanged={refresh} />
    </>
  );
}
