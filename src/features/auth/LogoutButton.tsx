import { useNavigate } from 'react-router';
import { copy } from '../../content/copy';
import { useAuth } from './useAuth';

// Signing out lands on the public guest home. The page is replaced first, then the session ends: the other way round
// the route guards would see "signed out" while still on a protected page and send the visitor to /login. Protected
// URLs stay protected (Back or a typed address reaches the guard, which redirects a signed-out visitor to /login).
// `danger` is the centred red button on Settings; everywhere else it is a normal secondary button.
export function LogoutButton({ danger = false }: { danger?: boolean }) {
  const { signOut } = useAuth();
  const navigate = useNavigate();
  async function handleClick() {
    void navigate('/home', { replace: true });
    await signOut();
  }
  return (
    <button type="button" className={danger ? 'btn btn--danger settings-logout' : 'btn btn--secondary'} onClick={() => void handleClick()}>
      {copy.auth.common.logout}
    </button>
  );
}
