import type { ReactNode } from 'react';
import { Link, useLocation } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';
import { useAuth } from '../../features/auth/useAuth';
import { useHomePath } from '../../features/auth/useHomePath';
import './top-nav.css';

interface TopNavProps {
  /** Optional custom right-side action (e.g., Settings link on mobile donor dashboard). */
  right?: ReactNode;
}

/** Shared sticky top navigation bar across all guest, info, auth, donor, and settings pages. */
export function TopNav({ right }: TopNavProps) {
  const { pathname, hash } = useLocation();
  const auth = useAuth();
  const home = useHomePath();
  const signedIn = auth.status === 'signedIn';
  const signedInDonor = signedIn && home === '/dashboard';
  const signedInAdmin = signedIn && home === '/admin';

  const isContribute = pathname === '/home' && hash === '#contribute';
  const isHome = pathname === '/home' && !isContribute;
  const isGuide = pathname === '/instructions';
  const isDash = pathname === '/dashboard';
  const isHistory = pathname === '/settings/history';
  const isMembers = pathname === '/settings' || pathname === '/settings/profile' || pathname === '/settings/add-member';
  const isLogin = pathname === '/login';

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
              <Link className={`top-nav__link${isDash ? ' is-active' : ''}`} to="/dashboard" aria-current={isDash ? 'page' : undefined}>
                Dashboard
              </Link>
              <Link className={`top-nav__link${isHistory ? ' is-active' : ''}`} to="/settings/history" aria-current={isHistory ? 'page' : undefined}>
                History
              </Link>
              <Link className={`top-nav__link${isMembers ? ' is-active' : ''}`} to="/settings" aria-current={isMembers ? 'page' : undefined}>
                Members
              </Link>
              <Link className={`top-nav__link${isGuide ? ' is-active' : ''}`} to="/instructions" aria-current={isGuide ? 'page' : undefined}>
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
              <Link className={`top-nav__link${isGuide ? ' is-active' : ''}`} to="/instructions" aria-current={isGuide ? 'page' : undefined}>
                Guide
              </Link>
            </>
          ) : (
            <>
              <Link className={`top-nav__link${isContribute ? ' is-active' : ''}`} to="/home#contribute">
                Contribute
              </Link>
              <Link className={`top-nav__link${isGuide ? ' is-active' : ''}`} to="/instructions" aria-current={isGuide ? 'page' : undefined}>
                Guide
              </Link>
            </>
          )}
        </nav>

        <div className="top-nav__right">
          {right ??
            (!signedIn && !isLogin ? (
              <Link className="top-nav__action" to="/login">
                {copy.header.loginRegister}
              </Link>
            ) : null)}
        </div>
      </div>
    </header>
  );
}
