import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { LogoutButton } from '../auth/LogoutButton';
import './settings.css';

// Account: Change password and Log out (about the login, not about one member).
export function AccountCard() {
  return (
    <section className="settings-account" aria-labelledby="settings-account-title">
      <h2 id="settings-account-title" className="settings-section-title">
        {copy.settings.accountTitle}
      </h2>
      <Card className="settings-rows">
        <Link className="settings-row" to="/change-password">
          <span className="settings-row__text">
            <span className="settings-row__title">{copy.settings.changePasswordRow}</span>
            <span className="settings-row__sub">{copy.settings.changePasswordSub}</span>
          </span>
          <span className="settings-row__chevron" aria-hidden="true">
            ›
          </span>
        </Link>
        <div className="settings-row settings-row--action">
          <LogoutButton />
        </div>
      </Card>
    </section>
  );
}
