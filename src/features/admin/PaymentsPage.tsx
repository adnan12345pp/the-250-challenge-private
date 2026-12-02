import { useCallback, useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { formatCycleLabel } from '../dashboard/status';
import { getEarlierPending, getOverview, getQueue } from './api';
import { BulkBar } from './BulkBar';
import { earlierPendingLink, earlierPendingMessage, NO_EARLIER_PENDING } from './earlierPending';
import { currentCycleIST } from './history';
import { useListParams } from './listParams';
import { Pager } from './Pager';
import { PaymentCard } from './PaymentCard';
import { monthOptions, parseQueueMonth } from './queueMonth';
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

const NO_ROWS: readonly QueueRow[] = [];

// /admin/payments: the verification queue of one month (the current one by default; an earlier one to handle claims
// that were still waiting when the month rolled). Month, filters, search and page live in the URL.
export function PaymentsPage() {
  const [selection, setSelection] = useState<Selection>(NO_SELECTION);
  const [flash, setFlash] = useState<string | null>(null);
  // a changed filter, search or page clears the bulk selection
  const clearSelection = useCallback(() => setSelection(NO_SELECTION), []);
  const { params, search, page, text, setText, update } = useListParams(clearSelection);
  const filter = parseFilter(params.get('status'));
  const includeInactive = params.get('inactive') === '1';
  const currentCycle = currentCycleIST();
  // null = the current month
  const month = parseQueueMonth(params.get('month'), currentCycle);
  const earlierMonth = month === null ? null : formatCycleLabel(month);

  // the month travels with the rows, so rows of one month are never shown (or acted on) under another month's label
  const loadQueue = useCallback(
    async () => ({ month, ...(await getQueue({ filter, search, includeInactive, page, month })) }),
    [filter, search, includeInactive, page, month],
  );
  const queue = useKeptRemote(loadQueue);
  const data = queue.data !== null && queue.data.month === month ? queue.data : null;
  const loadOverview = useCallback(() => getOverview(month), [month]);
  const overview = useKeptRemote(loadOverview);
  const totals =
    overview.data !== null && (month === null ? overview.data.cycle.is_current : overview.data.cycle.id === month)
      ? overview.data.totals
      : null;
  // Claims of earlier months that are still waiting: they fill the month chooser and, on the current month, the banner
  const loadEarlier = useCallback(() => getEarlierPending(currentCycle), [currentCycle]);
  const earlier = useKeptRemote(loadEarlier);
  const earlierText = month === null && earlier.data ? earlierPendingMessage(earlier.data) : null;
  const oldest = earlier.data?.oldest ?? null;

  const rows = data?.rows ?? NO_ROWS;
  const total = data?.total ?? 0;
  const live = useMemo(() => pruneSelection(selection, rows), [selection, rows]);

  // a page past the end (rows were handled meanwhile): go back to the first page
  useEffect(() => {
    if (!queue.loading && data !== null && rows.length === 0 && total > 0 && page > 1) update({ page: null });
  }, [queue.loading, data, rows.length, total, page, update]);

  function refresh() {
    queue.reload();
    overview.reload();
    earlier.reload();
  }

  function handleDone(notice: string | null) {
    setFlash(notice ?? copy.admin.payments.refreshed);
    refresh();
  }

  // another month: forget the last message, the ticked rows and a typed search
  function leaveMonth() {
    setFlash(null);
    clearSelection();
    setText('');
  }

  function countFor(value: QueueFilter): number | null {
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
  const busy = queue.loading && data !== null;

  return (
    <>
      <h1 className="admin-title">{copy.admin.payments.title}</h1>
      <p className="admin-intro">{copy.admin.payments.intro}</p>

      {earlierText && oldest !== null && (
        <Notice tone="error" title={copy.admin.payments.earlierPending.title}>
          <p>{earlierText}</p>
          <p className="earlier-pending__link">
            <Link to={earlierPendingLink(oldest)} onClick={leaveMonth}>
              {fill(copy.admin.payments.earlierPending.open, { month: formatCycleLabel(oldest) })}
            </Link>
          </p>
        </Notice>
      )}

      <div className="admin-search">
        <label className="admin-search__label" htmlFor="admin-queue-month">
          {copy.admin.payments.month.label}
        </label>
        <select
          id="admin-queue-month"
          className="admin-input"
          value={month ?? ''}
          onChange={(event) => {
            leaveMonth();
            update({ month: event.target.value === '' ? null : event.target.value, q: null, page: null });
          }}
        >
          {monthOptions(currentCycle, earlier.data ?? NO_EARLIER_PENDING, month).map((option) => (
            <option key={option.value} value={option.value}>
              {option.label}
            </option>
          ))}
        </select>
      </div>

      {earlierMonth !== null && <Notice>{fill(copy.admin.payments.month.viewing, { month: earlierMonth, name: earlierMonth.split(' ')[0] })}</Notice>}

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

      {data === null && !queue.error && (
        <>
          <span className="visually-hidden" role="status">
            {copy.states.loading}
          </span>
          <ul className="admin-list">
            {[0, 1, 2].map((i) => (
              <PaymentCard key={i} ghost row={GHOST_ROW} selected={false} onToggle={noop} onDone={noop} />
            ))}
          </ul>
        </>
      )}

      {data !== null && rows.length === 0 && !queue.error && (
        <Card>
          <p className="admin-intro">
            {search !== ''
              ? copy.admin.payments.emptySearch
              : filter === 'PENDING'
                ? earlierMonth === null
                  ? copy.admin.payments.emptyPending
                  : fill(copy.admin.payments.month.emptyPending, { month: earlierMonth })
                : copy.admin.payments.empty}
          </p>
        </Card>
      )}

      {data !== null && rows.length > 0 && (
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
                // a new card for another month or another claim, so an open confirm panel never carries over
                key={`${month ?? 'current'}-${row.profile_id}-${row.claim_id ?? ''}`}
                earlierMonth={earlierMonth}
                row={row}
                selected={row.claim_id !== null && live.has(row.claim_id)}
                onToggle={(r) => setSelection(toggleSelection(live, r))}
                onDone={handleDone}
              />
            ))}
          </ul>

          <Pager page={page} total={total} rowsOnPage={rows.length} onPage={(value) => update({ page: value })} />
        </>
      )}

      <BulkBar
        key={month ?? 'current'}
        earlierMonth={earlierMonth}
        selection={live}
        onClear={() => setSelection(NO_SELECTION)}
        onChanged={refresh}
      />
    </>
  );
}
