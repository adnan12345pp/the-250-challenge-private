import { copy } from '../../content/copy';
import { useAuth } from './useAuth';

export function LogoutButton() {
  const { signOut } = useAuth();
  return (
    <button type="button" className="btn btn--secondary" onClick={() => void signOut()}>
      {copy.auth.common.logout}
    </button>
  );
}
