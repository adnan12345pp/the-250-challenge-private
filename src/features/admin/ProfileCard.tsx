import { useState } from 'react';
import { Link } from 'react-router';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { formatDateIST, formatPhone, pluralText } from './format';
import { sharesLogin, type DirectoryRow } from './profiles';
import { ReleaseLogin } from './ReleaseLogin';
import { ResetPassword } from './ResetPassword';
import '../dashboard/dashboard.css';
import './admin.css';

const STATUS_CHIP: Record<DirectoryRow['status'], string> = {
  ACTIVE: 'verified',
  DEACTIVATION_SCHEDULED: 'pending',
  DEACTIVATED: 'deactivated',
};

interface ProfileCardProps {
  row: DirectoryRow;
  // a release finished: the list should be reloaded
  onChanged?: () => void;
  // loading placeholder: same card, nothing clickable
  ghost?: boolean;
}

type Panel = 'none' | 'reset' | 'release';

// One donor profile: the summary always, the details and the actions when opened.
export function ProfileCard({ row, onChanged, ghost = false }: ProfileCardProps) {
  const text = copy.admin.profiles;
  const [open, setOpen] = useState(false);
  const [panel, setPanel] = useState<Panel>('none');

  function toggle() {
    setOpen((was) => !was);
    // collapsing drops an open panel (and with it a shown password)
    setPanel('none');
  }

  return (
    <li className={ghost ? 'prof-card is-ghost' : 'prof-card'} aria-hidden={ghost || undefined}>
      <div className="prof-card__head">
        <div className="prof-card__who">
          <p className="pay-row__name">{row.full_name}</p>
          <p className="pay-row__meta">
            {row.care_of ? `${fill(text.careOf, { name: row.care_of })} · ` : ''}
            {formatPhone(row.phone_number)}
          </p>
        </div>
        <span className={`status-chip status-chip--${STATUS_CHIP[row.status]}`}>{text.status[row.status]}</span>
      </div>

      <div className="prof-card__chips">
        <span className="prof-card__fact">
          {text.sharesLabel}: {row.shares === null ? text.noShares : formatNumber(row.shares)}
        </span>
        {sharesLogin(row) && (
          <span className="prof-card__login">{pluralText(row.login_profile_count, text.loginOne, text.loginMany)}</span>
        )}
      </div>

      <button type="button" className="btn btn--secondary btn--block" disabled={ghost} aria-expanded={open} onClick={toggle}>
        {open ? text.collapse : text.expand}
      </button>

      {open && (
        <div className="prof-card__details">
          <dl className="prof-card__facts">
            <div>
              <dt>{text.phoneLabel}</dt>
              <dd>{formatPhone(row.phone_number)}</dd>
            </div>
            <div>
              <dt>{text.refLabel}</dt>
              <dd className="pay-row__ref">{row.payment_ref ?? '—'}</dd>
            </div>
            <div>
              <dt>{text.joinedLabel}</dt>
              <dd>{formatDateIST(row.joined_at)}</dd>
            </div>
            <div>
              <dt>{text.nextSharesLabel}</dt>
              <dd>{row.next_shares === null ? '—' : formatNumber(row.next_shares)}</dd>
            </div>
          </dl>
          {!row.has_login && <p className="pay-row__field-note">{text.noLogin}</p>}

          {panel === 'none' && (
            <div className="prof-card__actions">
              <Link className="btn btn--secondary" to={`/admin/history?profile=${encodeURIComponent(row.profile_id)}`}>
                {text.viewHistory}
              </Link>
              {row.has_login && (
                <button type="button" className="btn btn--danger" onClick={() => setPanel('reset')}>
                  {text.resetPassword}
                </button>
              )}
              {row.has_login && (
                <button type="button" className="btn btn--danger" onClick={() => setPanel('release')}>
                  {text.releaseLogin}
                </button>
              )}
            </div>
          )}

          {panel === 'reset' && <ResetPassword profile={row} onClose={() => setPanel('none')} />}
          {panel === 'release' && (
            <ReleaseLogin
              profile={row}
              onClose={() => setPanel('none')}
              onReleased={() => {
                setPanel('none');
                onChanged?.();
              }}
            />
          )}
        </div>
      )}
    </li>
  );
}
