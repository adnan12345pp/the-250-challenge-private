import { createContext } from 'react';
import type { Session, User } from '@supabase/supabase-js';

export type AuthStatus = 'loading' | 'signedOut' | 'signedIn';

export interface AuthValue {
  status: AuthStatus;
  session: Session | null;
  user: User | null;
  // null while the admin check is running; false when signed out or not an admin
  isAdmin: boolean | null;
  signOut: () => Promise<void>;
}

export const AuthContext = createContext<AuthValue | null>(null);
