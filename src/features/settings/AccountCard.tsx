import { Link } from 'react-router';
import { copy } from '../../content/copy';
import { LogoutButton } from '../auth/LogoutButton';
import './settings.css';

// Rows of the ACCOUNT group: Change password and Log out (about the login, not about one member).
export function AccountRows() {
  return (
    <>
      <Link className="settings-row" to="/change-password">
        <span className="settings-row__text">
          <span className="settings-row__title">{copy.settings.changePasswordRow}</span>
          <span className="settings-row__sub">{copy.settings.changePasswordSub}</span>
        </span>
        <span className="settings-row__chevron" aria-hidden="true">
          ›
        </span>
      </Link>
      <LogoutButton asRow />
    </>
  );
}
