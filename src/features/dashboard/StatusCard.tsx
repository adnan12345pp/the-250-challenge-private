import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { Notice } from '../../components/ui/Notice';
import { copy, fill } from '../../content/copy';
import { formatNumber, formatShares } from '../../lib/format';
import {
  describeState,
  changeSharesPath,
  earlierPendingNotice,
  formatCycleLabel,
  nextMonthAmount,
  type DashboardState,
  type MyStatus,
} from './status';

function chip(status: MyStatus, state: DashboardState): { label: string; modifier: string } {
  if (state.kind === 'deactivated') return { label: copy.status.deactivated, modifier: 'deactivated' };
  switch (status.payment_status) {
    case 'VERIFIED':
      return { label: copy.status.verified, modifier: 'verified' };
    case 'PENDING':
      return { label: copy.status.pending, modifier: 'pending' };
    case 'REJECTED':
      return { label: copy.status.rejected, modifier: 'rejected' };
    case 'NOT_PAID':
      return { label: copy.status.notPaid, modifier: 'notpaid' };
  }
}

function message(status: MyStatus, state: DashboardState): { text: string; tone: 'info' | 'error' } | null {
  const month = formatCycleLabel(status.cycle_id);
  switch (state.kind) {
    case 'deactivated':
      return { text: copy.dashboard.deactivated, tone: 'info' };
    case 'verified':
      return { text: fill(copy.dashboard.verified, { month }), tone: 'info' };
    case 'pending':
      return { text: copy.dashboard.pending, tone: 'info' };
    case 'rejected':
      return { text: copy.dashboard.rejected, tone: 'error' };
    case 'notOpen':
      return { text: copy.dashboard.notOpen, tone: 'info' };
    case 'pay':
      // a reversed payment reads "not paid"; say why the month is open again
      return status.status_reason_kind === 'REVERSED' ? { text: copy.dashboard.reversed, tone: 'info' } : null;
  }
}

// Current-month status of one profile. No payment history is shown anywhere.
export function StatusCard({ status }: { status: MyStatus }) {
  const state = describeState(status);
  const badge = chip(status, state);
  const note = message(status, state);
  const earlier = earlierPendingNotice(status);

  return (
    <Card className="status-card">
      <div className="status-card__head">
        <div>
          <h2 className="status-card__name">{status.full_name}</h2>
          <p className="status-card__sub">
            {status.care_of ? fill(copy.dashboard.careOf, { name: status.care_of }) : ' '}
          </p>
        </div>
        <span className={`status-chip status-chip--${badge.modifier}`}>{badge.label}</span>
      </div>

      <p className="status-card__month">{formatCycleLabel(status.cycle_id)}</p>

      <dl className="status-card__figures">
        <div>
          <dt>{copy.dashboard.sharesLabel}</dt>
          <dd>{status.shares === null ? '—' : formatNumber(status.shares)}</dd>
        </div>
        <div>
          <dt>{copy.dashboard.amountLabel}</dt>
          <dd>{status.expected_amount === null ? '—' : `₹${formatNumber(status.expected_amount)}`}</dd>
        </div>
      </dl>

      {status.is_active && (
        <Link className="status-card__change-shares" to={changeSharesPath(status.profile_id)}>
          {copy.dashboard.changeShares}
        </Link>
      )}

      {status.next_shares !== null && (
        <p className="status-card__next">
          {fill(copy.dashboard.nextShares, {
            shares: formatShares(status.next_shares),
            amount: formatNumber(nextMonthAmount(status.next_shares)),
          })}
        </p>
      )}

      {earlier !== null && <Notice>{earlier}</Notice>}
      {state.scheduledFrom && (
        <Notice>{fill(copy.dashboard.deactivationScheduled, { month: formatCycleLabel(state.scheduledFrom) })}</Notice>
      )}
      {note && <Notice tone={note.tone}>{note.text}</Notice>}
      {status.status_reason !== null && (
        <Notice>{fill(copy.dashboard.statusReason, { reason: status.status_reason })}</Notice>
      )}
    </Card>
  );
}
