import { Link, useLocation } from 'react-router';
import { useAuth } from '../../features/auth/useAuth';
import { useHomePath } from '../../features/auth/useHomePath';
import './bottom-nav.css';

function HomeIcon({ filled }: { filled?: boolean }) {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill={filled ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M3 10.5L12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z" />
    </svg>
  );
}

function DashboardIcon({ filled }: { filled?: boolean }) {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill={filled ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <rect x="3" y="3" width="7" height="9" rx="1" />
      <rect x="14" y="3" width="7" height="5" rx="1" />
      <rect x="14" y="12" width="7" height="9" rx="1" />
      <rect x="3" y="16" width="7" height="5" rx="1" />
    </svg>
  );
}

function QrIcon() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <rect x="3" y="3" width="7" height="7" rx="1" />
      <rect x="14" y="3" width="7" height="7" rx="1" />
      <rect x="3" y="14" width="7" height="7" rx="1" />
      <path d="M14 14h3v3h-3zM19 17h2v4h-4v-2" />
    </svg>
  );
}

function HistoryIcon() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M9 5H7a2 2 0 0 0-2 2v12l3-2 3 2 3-2 3 2V7a2 2 0 0 0-2-2h-2" />
      <rect x="9" y="3" width="6" height="4" rx="1" />
      <path d="M9 11h6M9 15h4" />
    </svg>
  );
}

function MembersIcon({ filled }: { filled?: boolean }) {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill={filled ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <circle cx="9" cy="7" r="4" />
      <path d="M2 21v-2a4 4 0 0 1 4-4h6a4 4 0 0 1 4 4v2" />
      <path d="M16 3.13a4 4 0 0 1 0 7.75M22 21v-2a4 4 0 0 0-3-3.87" />
    </svg>
  );
}

function GuideIcon() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <circle cx="12" cy="12" r="9" />
      <path d="M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3" />
      <circle cx="12" cy="17" r="0.5" fill="currentColor" />
    </svg>
  );
}

function LoginIcon() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4" />
      <polyline points="10 17 15 12 10 7" />
      <line x1="15" y1="12" x2="3" y2="12" />
    </svg>
  );
}

/** Floating pill bottom navigation bar shown ONLY on mobile (< 768px); hidden on tablet & laptop/desktop. */
export function BottomNav() {
  const { pathname, hash } = useLocation();
  const auth = useAuth();
  const home = useHomePath();
  const signedIn = auth.status === 'signedIn';
  const signedInDonor = signedIn && home === '/dashboard';
  const signedInAdmin = signedIn && home === '/admin';

  const isContribute = pathname === '/home' && hash === '#contribute';
  const isHome = pathname === '/home' && !isContribute;

  if (signedInDonor) {
    const isDash = pathname === '/dashboard';
    const isHistory = pathname === '/settings/history';
    const isMembers = pathname === '/settings' || pathname === '/settings/profile' || pathname === '/settings/add-member';

    return (
      <nav className="bottom-nav" aria-label="Primary navigation">
        <Link to="/home" className={`bottom-nav__link${isHome ? ' is-active' : ''}`} aria-current={isHome ? 'page' : undefined}>
          <HomeIcon filled={isHome} />
          <span>Home</span>
        </Link>
        <Link to="/dashboard" className={`bottom-nav__link${isDash ? ' is-active' : ''}`} aria-current={isDash ? 'page' : undefined}>
          <DashboardIcon filled={isDash} />
          <span>Dashboard</span>
        </Link>
        <Link to="/settings/history" className={`bottom-nav__link${isHistory ? ' is-active' : ''}`} aria-current={isHistory ? 'page' : undefined}>
          <HistoryIcon />
          <span>History</span>
        </Link>
        <Link to="/settings" className={`bottom-nav__link${isMembers ? ' is-active' : ''}`} aria-current={isMembers ? 'page' : undefined}>
          <MembersIcon filled={isMembers} />
          <span>Members</span>
        </Link>
      </nav>
    );
  }

  const isGuide = pathname === '/instructions';

  if (signedInAdmin) {
    return (
      <nav className="bottom-nav" aria-label="Primary navigation">
        <Link to="/home" className={`bottom-nav__link${isHome ? ' is-active' : ''}`} aria-current={isHome ? 'page' : undefined}>
          <HomeIcon filled={isHome} />
          <span>Home</span>
        </Link>
        <Link to="/home#contribute" className={`bottom-nav__link${isContribute ? ' is-active' : ''}`}>
          <QrIcon />
          <span>Contribute</span>
        </Link>
        <Link to="/instructions" className={`bottom-nav__link${isGuide ? ' is-active' : ''}`} aria-current={isGuide ? 'page' : undefined}>
          <GuideIcon />
          <span>Guide</span>
        </Link>
        <Link to="/admin" className="bottom-nav__link">
          <DashboardIcon />
          <span>Admin</span>
        </Link>
      </nav>
    );
  }

  const isLogin = pathname === '/login' || pathname === '/signup';

  return (
    <nav className="bottom-nav" aria-label="Primary navigation">
      <Link to="/home" className={`bottom-nav__link${isHome ? ' is-active' : ''}`} aria-current={isHome ? 'page' : undefined}>
        <HomeIcon filled={isHome} />
        <span>Home</span>
      </Link>
      <Link to="/home#contribute" className={`bottom-nav__link${isContribute ? ' is-active' : ''}`}>
        <QrIcon />
        <span>Contribute</span>
      </Link>
      <Link to="/instructions" className={`bottom-nav__link${isGuide ? ' is-active' : ''}`} aria-current={isGuide ? 'page' : undefined}>
        <GuideIcon />
        <span>Guide</span>
      </Link>
      <Link to={signedIn && home !== '/home' ? home : '/login'} className={`bottom-nav__link${isLogin ? ' is-active' : ''}`} aria-current={isLogin ? 'page' : undefined}>
        <LoginIcon />
        <span>{signedIn ? 'Account' : 'Log in'}</span>
      </Link>
    </nav>
  );
}
