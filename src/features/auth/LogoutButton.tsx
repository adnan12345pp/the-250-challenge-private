import { useNavigate } from 'react-router';
import { copy } from '../../content/copy';
import { useAuth } from './useAuth';

// Signing out lands on the public guest home. The page is replaced first, then the session ends: the other way round
// the route guards would see "signed out" while still on a protected page and send the visitor to /login. Protected
// URLs stay protected (Back or a typed address reaches the guard, which redirects a signed-out visitor to /login).
// `asRow` draws it as a row of the Settings list (same row pattern); everywhere else it is a normal button.
export function LogoutButton({ asRow = false }: { asRow?: boolean }) {
  const { signOut } = useAuth();
  const navigate = useNavigate();
  async function handleClick() {
    void navigate('/home', { replace: true });
    await signOut();
  }
  if (asRow) {
    return (
      <button type="button" className="settings-row settings-row--button" onClick={() => void handleClick()}>
        <span className="settings-row__text">
          <span className="settings-row__title">{copy.auth.common.logout}</span>
        </span>
      </button>
    );
  }
  return (
    <button type="button" className="btn btn--secondary" onClick={() => void handleClick()}>
      {copy.auth.common.logout}
    </button>
  );
}
