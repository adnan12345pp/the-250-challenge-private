import { Link } from 'react-router';
import { copy } from '../../content/copy';
import { canAddProfile, profileCountText, profileLimitText } from './profiles';
import './settings.css';

// Rows for a grouped card. One row pattern everywhere: title, optional subtitle, optional chevron (see .settings-row).

// "Payment history" row of the MORE group: every member of the login, every month.
export function PaymentHistoryRow() {
  return (
    <Link className="settings-row" to="/settings/history">
      <span className="settings-row__text">
        <span className="settings-row__title">{copy.paymentHistory.title}</span>
        <span className="settings-row__sub">{copy.paymentHistory.rowSub}</span>
      </span>
      <span className="settings-row__chevron" aria-hidden="true">
        ›
      </span>
    </Link>
  );
}

// "Edit details" row of the selected member.
export function EditDetailsRow({ profileId }: { profileId: string }) {
  return (
    <Link className="settings-row" to={`/settings/profile?p=${encodeURIComponent(profileId)}`}>
      <span className="settings-row__text">
        <span className="settings-row__title">{copy.settings.editRow}</span>
        <span className="settings-row__sub">{copy.settings.editRowSub}</span>
      </span>
      <span className="settings-row__chevron" aria-hidden="true">
        ›
      </span>
    </Link>
  );
}

// "Instructions": the guide page. The router state makes its back button return here.
export function InstructionsRow() {
  return (
    <Link className="settings-row" to="/instructions" state={{ from: 'settings' }}>
      <span className="settings-row__text">
        <span className="settings-row__title">{copy.instructions.title}</span>
        <span className="settings-row__sub">{copy.instructions.rowSub}</span>
      </span>
      <span className="settings-row__chevron" aria-hidden="true">
        ›
      </span>
    </Link>
  );
}

interface AddMemberRowProps {
  // the selected member (the Add screen goes back to it)
  profileId: string;
  // all members on this login, deactivated ones included (they count towards the limit)
  profileCount: number;
}

// "Add a new member" with the "x of 10 members" count. At the limit it is a plain text row, not a link.
export function AddMemberRow({ profileId, profileCount }: AddMemberRowProps) {
  if (!canAddProfile(profileCount)) {
    return (
      <div className="settings-row settings-row--disabled" aria-disabled="true">
        <span className="settings-row__text">
          <span className="settings-row__title">{copy.settings.addRow}</span>
          <span className="settings-row__sub">{profileLimitText()}</span>
        </span>
      </div>
    );
  }
  return (
    <Link className="settings-row" to={`/settings/add-member?p=${encodeURIComponent(profileId)}`}>
      <span className="settings-row__text">
        <span className="settings-row__title">{copy.settings.addRow}</span>
        <span className="settings-row__sub">{profileCountText(profileCount)}</span>
      </span>
      <span className="settings-row__chevron" aria-hidden="true">
        ›
      </span>
    </Link>
  );
}
