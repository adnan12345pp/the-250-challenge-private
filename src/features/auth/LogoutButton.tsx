import { useNavigate } from 'react-router';
import { copy } from '../../content/copy';
import { useAuth } from './useAuth';

// Signing out lands on the public guest home. The page is replaced first, then the session ends: the other way round
// the route guards would see "signed out" while still on a protected page and send the visitor to /login. Protected
// URLs stay protected (Back or a typed address reaches the guard, which redirects a signed-out visitor to /login).
export function LogoutButton() {
  const { signOut } = useAuth();
  const navigate = useNavigate();
  async function handleClick() {
    void navigate('/home', { replace: true });
    await signOut();
  }
  return (
    <button type="button" className="btn btn--secondary" onClick={() => void handleClick()}>
      {copy.auth.common.logout}
    </button>
  );
}
