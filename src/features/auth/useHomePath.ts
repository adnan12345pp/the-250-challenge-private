import { homePathFor } from './homePath';
import { useAuth } from './useAuth';

// The "home" link target for the current visitor (see homePathFor).
export function useHomePath(): string {
  const auth = useAuth();
  return homePathFor(auth);
}
