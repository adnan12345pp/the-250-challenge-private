import { useEffect, useState, type ReactNode } from 'react';
import { Navigate, useLocation } from 'react-router';
import { Card } from '../../components/ui/Card';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { GuestFooter } from '../guest/GuestFooter';
import { mustChangePassword } from './mustChange';
import { useAuth } from './useAuth';
import './auth.css';

// donor pages that are longer than a screen once loaded (see .page-tall)
const TALL_PATHS: readonly string[] = ['/dashboard', '/settings', '/settings/add-member', '/settings/history'];

// `footer`: the page being waited for has the shared footer, so the loading screen has it in the same place.
function GuardLoading({ footer = false, tall = false }: { footer?: boolean; tall?: boolean }) {
  const card = (
    <Card>
      <span className="visually-hidden" role="status">
        {copy.states.loading}
      </span>
      <div className="auth-form">
        <Skeleton variant="line" />
        <Skeleton variant="control" />
      </div>
    </Card>
  );
  if (!footer) return <main className="auth-page">{card}</main>;
  return (
    <div className={tall ? 'auth-page page-shell page-tall' : 'auth-page page-shell'}>
      <main>{card}</main>
      <GuestFooter />
    </div>
  );
}

function useFrom(): string {
  const location = useLocation();
  return `${location.pathname}${location.search}`;
}

// Signed-out visitors go to /login and come back afterwards. An account that must change its
// password (after an admin reset) is sent to /change-password, except on that page itself.
export function RequireAuth({ children, allowMustChange = false }: { children: ReactNode; allowMustChange?: boolean }) {
  const auth = useAuth();
  const from = useFrom();
  const { pathname } = useLocation();
  if (auth.status === 'loading') return <GuardLoading footer tall={TALL_PATHS.includes(pathname)} />;
  if (auth.status === 'signedOut') return <Navigate to="/login" replace state={{ from }} />;
  if (!allowMustChange && mustChangePassword(auth.user)) return <Navigate to="/change-password" replace />;
  return <>{children}</>;
}

// Admin status comes from the is_admin RPC (never from reading admin_account). Fails closed.
export function RequireAdmin({ children }: { children: ReactNode }) {
  const auth = useAuth();
  const from = useFrom();
  if (auth.status === 'loading') return <GuardLoading />;
  if (auth.status === 'signedOut') return <Navigate to="/login" replace state={{ from }} />;
  if (mustChangePassword(auth.user)) return <Navigate to="/change-password" replace />;
  if (auth.isAdmin === null) return <GuardLoading />;
  if (!auth.isAdmin) return <Navigate to="/dashboard" replace />;
  return <>{children}</>;
}

// Signed-in visitors are sent to /dashboard. The decision is made ONCE, on first load: a session can
// appear in the middle of signup (and, with the OTP flag on, password reset), and those flows must
// not be interrupted.
export function RedirectIfSignedIn({ children }: { children: ReactNode }) {
  const auth = useAuth();
  const [decision, setDecision] = useState<'pending' | 'redirect' | 'stay'>('pending');

  useEffect(() => {
    if (decision !== 'pending' || auth.status === 'loading') return;
    setDecision(auth.status === 'signedIn' ? 'redirect' : 'stay');
  }, [auth.status, decision]);

  if (decision === 'pending') return <GuardLoading />;
  if (decision === 'redirect') return <Navigate to="/dashboard" replace />;
  return <>{children}</>;
}
