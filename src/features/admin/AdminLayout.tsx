import { Link, NavLink, Outlet } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';
import { LogoutButton } from '../auth/LogoutButton';
import './admin.css';

const LINKS = [
  { to: '/admin', end: true, label: copy.admin.nav.dashboard },
  { to: '/admin/payments', end: false, label: copy.admin.nav.payments },
  { to: '/admin/profiles', end: false, label: copy.admin.nav.profiles },
  { to: '/admin/history', end: false, label: copy.admin.nav.history },
] as const;

function Nav({ className }: { className: string }) {
  return (
    <nav className={className} aria-label={copy.admin.nav.label}>
      {LINKS.map((link) => (
        <NavLink
          key={link.to}
          to={link.to}
          end={link.end}
          className={({ isActive }) => `admin-nav__link${isActive ? ' is-active' : ''}`}
        >
          {link.label}
        </NavLink>
      ))}
    </nav>
  );
}

function Brand() {
  return (
    <Link className="admin-brand" to="/home">
      <img className="admin-brand__logo" src={logo} alt="" />
      <span className="admin-brand__name">{copy.admin.brand}</span>
    </Link>
  );
}

// Shell of every /admin screen: a top bar and bottom tabs on a phone, a sidebar from 900px.
// Access is decided by RequireAdmin in the router; every RPC checks the admin again on the server.
export function AdminLayout() {
  return (
    <div className="admin-shell">
      <aside className="admin-side">
        <Brand />
        <Nav className="admin-nav" />
        <Link className="admin-nav__link admin-nav__home" to="/home">
          Home
        </Link>
      </aside>
      <div className="admin-body">
        <header className="admin-top">
          <Brand />
          <div className="admin-top__actions">
            <Link className="btn btn--secondary admin-top__home" to="/home">
              Home
            </Link>
            <LogoutButton />
          </div>
        </header>
        <main className="admin-main">
          <Outlet />
        </main>
      </div>
      <Nav className="admin-tabs" />
    </div>
  );
}
