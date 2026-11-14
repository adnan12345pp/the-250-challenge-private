import { Link } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';

export function GuestHeader() {
  return (
    <header className="guest-header">
      <div className="guest-header__brand">
        <img className="guest-header__logo" src={logo} alt="" />
        <span className="guest-header__name">{copy.brand.headerName}</span>
      </div>
      <Link className="guest-header__login" to="/login">
        {copy.header.loginRegister}
      </Link>
    </header>
  );
}
