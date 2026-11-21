import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { canAddProfile, profileCountText, profileLimitText } from './profiles';
import './settings.css';

interface ProfileLinksProps {
  profileId: string;
  // all profiles on this login, deactivated ones included (they count towards the limit)
  profileCount: number;
}

// "Edit profile" and "Add family member" rows. At the limit the second row is a plain text row, not a link.
export function ProfileLinks({ profileId, profileCount }: ProfileLinksProps) {
  const query = `?p=${encodeURIComponent(profileId)}`;
  const canAdd = canAddProfile(profileCount);

  return (
    <Card className="settings-rows">
      <Link className="settings-row" to={`/settings/profile${query}`}>
        <span className="settings-row__text">
          <span className="settings-row__title">{copy.settings.editRow}</span>
          <span className="settings-row__sub">{copy.settings.editRowSub}</span>
        </span>
        <span className="settings-row__chevron" aria-hidden="true">
          ›
        </span>
      </Link>
      {canAdd ? (
        <Link className="settings-row" to={`/settings/add-member${query}`}>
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
