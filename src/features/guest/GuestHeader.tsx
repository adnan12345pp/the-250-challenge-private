import { Link } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';
import { useHomePath } from '../auth/useHomePath';

export function GuestHeader() {
  // "/home" until someone is signed in and their role is known; then their dashboard (donor or admin)
  const home = useHomePath();
  const own = home !== '/home';
  return (
    <header className="guest-header">
      <div className="guest-header__brand">
        <img className="guest-header__logo" src={logo} alt="" />
        <span className="guest-header__name">{copy.brand.headerName}</span>
      </div>
      <Link className="guest-header__login" to={own ? home : '/login'}>
        {own ? copy.header.myDashboard : copy.header.loginRegister}
      </Link>
    </header>
  );
}
