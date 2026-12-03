import { Link } from 'react-router';
import { copy } from '../../content/copy';
import './settings.css';

// Rows of the ACCOUNT group (about the login, not about one member). Log out is a button below the group.
export function AccountRows() {
  return (
    <Link className="settings-row" to="/change-password">
      <span className="settings-row__text">
        <span className="settings-row__title">{copy.settings.changePasswordRow}</span>
        <span className="settings-row__sub">{copy.settings.changePasswordSub}</span>
      </span>
      <span className="settings-row__chevron" aria-hidden="true">
        ›
      </span>
    </Link>
  );
}
