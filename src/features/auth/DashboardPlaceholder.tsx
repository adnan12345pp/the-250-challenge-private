import { useLocation } from 'react-router';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Placeholder } from '../../components/ui/Placeholder';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { e164FromAuthPhone } from '../../lib/phone';
import { useRemote } from '../guest/hooks';
import { hasAnyProfile } from './api';
import { CompleteRegistration } from './CompleteRegistration';
import { LogoutButton } from './LogoutButton';
import { useAuth } from './useAuth';
import './auth.css';

// Placeholder dashboard. The only real content is the "Registration incomplete" notice and form,
// shown when the signed-in account has no donor profile yet.
export function DashboardPlaceholder() {
  const auth = useAuth();
  const location = useLocation();
  const { state, reload } = useRemote<boolean>(hasAnyProfile);
  const notice = ((location.state ?? null) as { notice?: unknown } | null)?.notice;

  return (
    <Placeholder name="Dashboard" path="/dashboard">
      <div className="auth-form">
        {state.status === 'loading' && (
          <>
            <span className="visually-hidden" role="status">
              {copy.states.loading}
            </span>
            <Skeleton variant="line" />
          </>
        )}

        {state.status === 'error' && <ErrorState message={copy.states.error} onRetry={reload} />}

        {state.status === 'ready' && !state.data && (
          <>
            <Notice title={copy.auth.incomplete.title}>
              {notice === 'capacity' ? copy.auth.incomplete.capacityBody : copy.auth.incomplete.body}
            </Notice>
            <CompleteRegistration phone={e164FromAuthPhone(auth.user?.phone)} onDone={reload} />
          </>
        )}

        <LogoutButton />
      </div>
    </Placeholder>
  );
}
