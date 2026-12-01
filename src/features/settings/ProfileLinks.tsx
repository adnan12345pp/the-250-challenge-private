import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { canAddProfile, profileCountText, profileLimitText } from './profiles';
import './settings.css';

// "Edit details" row of the selected member.
export function EditDetailsRow({ profileId }: { profileId: string }) {
  return (
    <Card className="settings-rows">
      <Link className="settings-row" to={`/settings/profile?p=${encodeURIComponent(profileId)}`}>
        <span className="settings-row__text">
          <span className="settings-row__title">{copy.settings.editRow}</span>
          <span className="settings-row__sub">{copy.settings.editRowSub}</span>
        </span>
        <span className="settings-row__chevron" aria-hidden="true">
          ›
        </span>
      </Link>
    </Card>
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
  const canAdd = canAddProfile(profileCount);
  return (
    <Card className="settings-rows">
      {canAdd ? (
        <Link className="settings-row" to={`/settings/add-member?p=${encodeURIComponent(profileId)}`}>
          <span className="settings-row__text">
            <span className="settings-row__title">{copy.settings.addRow}</span>
            <span className="settings-row__sub">{profileCountText(profileCount)}</span>
          </span>
          <span className="settings-row__chevron" aria-hidden="true">
            ›
          </span>
        </Link>
      ) : (
        <div className="settings-row settings-row--disabled" aria-disabled="true">
          <span className="settings-row__text">
            <span className="settings-row__title">{copy.settings.addRow}</span>
            <span className="settings-row__sub">{profileLimitText()}</span>
          </span>
        </div>
      )}
    </Card>
  );
}
