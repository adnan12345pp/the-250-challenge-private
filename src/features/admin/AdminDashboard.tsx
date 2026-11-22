import { useRef, useState } from 'react';
import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { ProgressBar } from '../../components/ui/ProgressBar';
import { copy, fill } from '../../content/copy';
import { formatNumber, formatRupees, percentOf } from '../../lib/format';
import { formatCycleLabel } from '../dashboard/status';
import { getOverview, initializeCycle } from './api';
import { formatDateIST, formatDateTimeIST, pluralText } from './format';
import { cronLine, cycleState, startedBy, type CycleState, type Overview } from './overview';
import { useKeptRemote } from './useKeptRemote';
import '../dashboard/dashboard.css';
import './admin.css';

// Same shape as a real overview, so the loading screen has the height of the loaded one.
const GHOST: Overview = {
  cycle: {
    id: '2026-11',
    exists: true,
    initialization_status: 'INITIALIZED',
    is_active: true,
    due_date: '2026-11-10',
    claims_open: true,
    is_current: true,
    initialized_at: '2026-11-01T18:31:00+00:00',
    initialized_by: 'ensure_current_cycle',
    snapshots: 100,
  },
  totals: {
    expected_amount: 100000,
    collected_amount: 50000,
    participants: 100,
    shares: 400,
    hidden_deactivated: 0,
    pending_count: 10,
    pending_amount: 10000,
    verified_count: 50,
    rejected_count: 1,
    unpaid_count: 39,
    unpaid_amount: 39000,
  },
  cron: { available: false, job_found: false, last_run_at: null, last_status: null, last_message: null },
};

const STATE_LABEL: Record<CycleState, { text: string; modifier: string }> = {
  open: { text: copy.admin.dashboard.stateOpen, modifier: 'verified' },
  closed: { text: copy.admin.dashboard.stateClosed, modifier: 'pending' },
  notInitialized: { text: copy.admin.dashboard.stateNotStarted, modifier: 'rejected' },
};

function cronText(overview: Overview): string {
  const line = cronLine(overview.cron);
  switch (line) {
    case 'unavailable':
      return copy.admin.dashboard.cronUnavailable;
    case 'notScheduled':
      return copy.admin.dashboard.cronNotScheduled;
    case 'noRuns':
      return copy.admin.dashboard.cronNoRuns;
    case 'lastRun':
      return fill(copy.admin.dashboard.cronLastRun, {
        date: formatDateTimeIST(overview.cron.last_run_at),
        status: overview.cron.last_status ?? '—',
      });
  }
}

function startedText(overview: Overview): string | null {
  const by = startedBy(overview.cycle);
  const date = formatDateTimeIST(overview.cycle.initialized_at);
  if (by === 'automatic') return fill(copy.admin.dashboard.startedByJob, { date });
  if (by === 'manual') return fill(copy.admin.dashboard.startedByAdmin, { date });
  return null;
}

interface CycleCardProps {
  overview: Overview;
  ghost: boolean;
  onStarted: () => void;
}

function CycleCard({ overview, ghost, onStarted }: CycleCardProps) {
  const { cycle } = overview;
  const state = cycleState(cycle);
  const label = STATE_LABEL[state];
  const month = formatCycleLabel(cycle.id);
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const locked = useRef(false);

  async function start() {
    if (locked.current) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    const result = await initializeCycle(cycle.id);
    if (result.ok) {
      setConfirming(false);
      onStarted();
    } else {
      setError(copy.admin.errors[result.key]);
    }
    locked.current = false;
    setBusy(false);
  }

  const started = state === 'notInitialized' ? null : startedText(overview);

  return (
    <Card className="cycle-card">
      <div className="cycle-card__head">
        <h2 className="cycle-card__month">{month}</h2>
        <span className={`status-chip status-chip--${label.modifier}`}>{label.text}</span>
      </div>

      {state === 'notInitialized' && <p className="cycle-card__line">{copy.admin.dashboard.notStartedBody}</p>}
      {state === 'closed' && <p className="cycle-card__line">{copy.admin.dashboard.closedBody}</p>}
      {started && <p className="cycle-card__line">{started}</p>}
      {cycle.exists && <p className="cycle-card__line">{fill(copy.admin.dashboard.due, { date: formatDateIST(cycle.due_date) })}</p>}
      <p className="cycle-card__line">{cronText(overview)}</p>

      {state === 'notInitialized' && !ghost && (
        <div className="cycle-card__panel">
          {!confirming ? (
            <button type="button" className="btn btn--primary btn--block" onClick={() => setConfirming(true)}>
              {copy.admin.dashboard.startNow}
            </button>
          ) : (
            <>
              <p className="pay-row__panel-text">{fill(copy.admin.dashboard.startConfirm, { month })}</p>
              <button type="button" className="btn btn--primary btn--block" disabled={busy} onClick={() => void start()}>
                {busy ? copy.admin.dashboard.starting : copy.admin.dashboard.startYes}
              </button>
              <button type="button" className="btn btn--secondary btn--block" disabled={busy} onClick={() => setConfirming(false)}>
                {copy.admin.payments.cancel}
              </button>
            </>
          )}
          {error && (
            <p className="pay-row__error" role="alert">
              {error}
            </p>
          )}
        </div>
      )}
    </Card>
  );
}

interface TileProps {
  title: string;
  figure: number;
  sub: string;
  to: string;
}

function Tile({ title, figure, sub, to }: TileProps) {
  return (
    <Link className="admin-tile" to={to}>
      <span className="admin-tile__label">{title}</span>
      <span className="admin-tile__figure">{formatNumber(figure)}</span>
      <span className="admin-tile__sub">{sub}</span>
    </Link>
  );
}

function OverviewView({ overview, ghost, onStarted }: { overview: Overview; ghost: boolean; onStarted: () => void }) {
  const t = overview.totals;
  const percent = percentOf(t.collected_amount, t.expected_amount);
  const hidden = t.hidden_deactivated;

  return (
    <div className={ghost ? 'admin-ghost' : undefined} aria-busy={ghost}>
      <div className="admin-main">
        <CycleCard overview={overview} ghost={ghost} onStarted={onStarted} />

        <Card className="cycle-card">
          <div className="cycle-card__progress">
            <p className="cycle-card__line">{copy.admin.dashboard.collectedTitle}</p>
            <p className="cycle-card__figure">
              {fill(copy.admin.dashboard.collectedOf, {
                collected: formatRupees(t.collected_amount),
                expected: formatRupees(t.expected_amount),
              })}
            </p>
            <ProgressBar value={t.collected_amount} max={t.expected_amount} label={copy.admin.dashboard.collectedTitle} />
            <p className="cycle-card__line">{fill(copy.admin.dashboard.collectedPercent, { percent })}</p>
          </div>
        </Card>

        <div className="admin-tiles">
          <Tile
            title={copy.admin.dashboard.pendingTitle}
            figure={t.pending_count}
            sub={formatRupees(t.pending_amount)}
            to="/admin/payments?status=PENDING"
          />
          <Tile
            title={copy.admin.dashboard.verifiedTitle}
            figure={t.verified_count}
            sub={formatRupees(t.collected_amount)}
            to="/admin/payments?status=VERIFIED"
          />
          <Tile
            title={copy.admin.dashboard.unpaidTitle}
            figure={t.unpaid_count}
            sub={formatRupees(t.unpaid_amount)}
            to="/admin/payments?status=UNPAID"
          />
          <Tile
            title={copy.admin.dashboard.rejectedTitle}
            figure={t.rejected_count}
            sub={pluralText(t.rejected_count, copy.admin.dashboard.profileOne, copy.admin.dashboard.profileMany)}
            to="/admin/payments?status=REJECTED"
          />
        </div>

        <p className="cycle-card__line">
          {fill(copy.admin.dashboard.participants, { count: formatNumber(t.participants) })}
          {hidden > 0 && ` ${pluralText(hidden, copy.admin.dashboard.hiddenOne, copy.admin.dashboard.hiddenMany)}`}
        </p>

        <Link className="btn btn--primary btn--block" to="/admin/payments">
          {copy.admin.dashboard.review}
        </Link>
      </div>
    </div>
  );
}

// /admin: this month at a glance and whether the month has started. All numbers come from admin_cycle_overview.
export function AdminDashboard() {
  const { data, error, reload } = useKeptRemote(getOverview);
  const [flash, setFlash] = useState<string | null>(null);

  function handleStarted() {
    if (data) setFlash(fill(copy.admin.dashboard.started, { month: formatCycleLabel(data.cycle.id) }));
    reload();
  }

  return (
    <>
      <h1 className="admin-title">{copy.admin.dashboard.title}</h1>

      {flash && <Notice>{flash}</Notice>}

      {data === null && error && (
        <Card>
          <ErrorState message={copy.states.error} onRetry={reload} />
        </Card>
      )}

      {data === null && !error && (
        <>
          <span className="visually-hidden" role="status">
            {copy.states.loading}
          </span>
          <OverviewView overview={GHOST} ghost onStarted={() => undefined} />
        </>
      )}

      {data !== null && (
        <>
          {error && (
            <Card>
              <ErrorState message={copy.states.error} onRetry={reload} />
            </Card>
          )}
          <OverviewView overview={data} ghost={false} onStarted={handleStarted} />
        </>
      )}
    </>
  );
}
