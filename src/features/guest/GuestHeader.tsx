import { Link, useLocation } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';
import { useHomePath } from '../auth/useHomePath';
import '../../components/ui/top-nav.css';

export function GuestHeader() {
  const { pathname, hash } = useLocation();
  const home = useHomePath();
  const own = home !== '/home';
  const signedInDonor = own && home === '/dashboard';
  const signedInAdmin = own && home === '/admin';
  const isContribute = pathname === '/home' && hash === '#contribute';
  const isHome = pathname === '/home' && !isContribute;

  return (
    <header className="top-nav">
      <div className="top-nav__inner">
        <Link className="top-nav__brand" to="/home">
          <img className="top-nav__logo" src={logo} alt="" />
          <span className="top-nav__name">{copy.brand.headerName}</span>
        </Link>
        <nav className="top-nav__links" aria-label="Primary navigation">
          <Link className={`top-nav__link${isHome ? ' is-active' : ''}`} to="/home" aria-current={isHome ? 'page' : undefined}>
            Home
          </Link>
          {signedInDonor ? (
            <>
              <Link className="top-nav__link" to="/dashboard">
                Dashboard
              </Link>
              <Link className="top-nav__link" to="/settings/history">
                History
              </Link>
              <Link className="top-nav__link" to="/settings">
                Members
              </Link>
              <Link className="top-nav__link" to="/instructions">
                Guide
              </Link>
            </>
          ) : signedInAdmin ? (
            <>
              <Link className={`top-nav__link${isContribute ? ' is-active' : ''}`} to="/home#contribute">
                Contribute
              </Link>
              <Link className="top-nav__link" to="/admin">
                Admin
              </Link>
              <Link className="top-nav__link" to="/instructions">
                Guide
              </Link>
            </>
          ) : (
            <>
              <Link className={`top-nav__link${isContribute ? ' is-active' : ''}`} to="/home#contribute">
                Contribute
              </Link>
              <Link className="top-nav__link" to="/instructions">
                Guide
              </Link>
            </>
          )}
        </nav>
        <div className="top-nav__right">
          {!own && (
            <Link className="top-nav__action" to="/login">
              {copy.header.loginRegister}
            </Link>
          )}
        </div>
      </div>
    </header>
  );
}
