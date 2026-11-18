import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { getSupabase } from '../../lib/supabase';
import { fetchIsAdmin, signOutUser } from './api';
import { AuthContext, type AuthStatus, type AuthValue } from './AuthContext';

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [status, setStatus] = useState<AuthStatus>('loading');
  const [adminState, setAdminState] = useState<{ userId: string; value: boolean } | null>(null);
  const settled = useRef(false);

  // Session state. The auth callback only sets state: awaiting Supabase calls inside it can deadlock.
  useEffect(() => {
    let active = true;

    const apply = (next: Session | null) => {
      settled.current = true;
      setSession(next);
      setStatus(next ? 'signedIn' : 'signedOut');
    };

    let unsubscribe: (() => void) | undefined;
    try {
      const supabase = getSupabase();
      const { data } = supabase.auth.onAuthStateChange((_event, next) => {
        if (active) apply(next);
      });
      unsubscribe = () => data.subscription.unsubscribe();

      void supabase.auth.getSession().then(
        ({ data: current }) => {
          if (active && !settled.current) apply(current.session);
        },
        () => {
          if (active && !settled.current) apply(null);
        },
      );
    } catch {
      // Environment problems are reported by main.tsx; treat the visitor as signed out.
      apply(null);
    }

    return () => {
      active = false;
      unsubscribe?.();
    };
  }, []);

  // Admin check, separate from the callback above and keyed by user id (token refreshes do not repeat it).
  const userId = session?.user.id ?? null;
  useEffect(() => {
    if (!userId) return;
    let active = true;
    void fetchIsAdmin().then((value) => {
      if (active) setAdminState({ userId, value });
    });
    return () => {
      active = false;
    };
  }, [userId]);

  const signOut = useCallback(async () => {
    await signOutUser();
  }, []);

  const value = useMemo<AuthValue>(() => {
    let isAdmin: boolean | null;
    if (status === 'signedOut') isAdmin = false;
    else if (status === 'signedIn' && adminState && adminState.userId === userId) isAdmin = adminState.value;
    else isAdmin = null;
    return { status, session, user: session?.user ?? null, isAdmin, signOut };
  }, [status, session, adminState, userId, signOut]);

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}
