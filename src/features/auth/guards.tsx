import { useEffect, useState, type ReactNode } from 'react';
import { Navigate, useLocation } from 'react-router';
import { Card } from '../../components/ui/Card';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { mustChangePassword } from './mustChange';
import { useAuth } from './useAuth';
import './auth.css';

function GuardLoading() {
  return (
    <main className="auth-page">
      <Card>
        <span className="visually-hidden" role="status">
          {copy.states.loading}
        </span>
        <div className="auth-form">
          <Skeleton variant="line" />
          <Skeleton variant="control" />
        </div>
      </Card>
    </main>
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
  if (auth.status === 'loading') return <GuardLoading />;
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
