import { useCallback, useEffect, useState } from 'react';
import { getGuestUpiInfo, getPublicStats, type GuestUpiInfo, type PublicStats } from './api';

export type RemoteState<T> =
  | { status: 'loading' }
  | { status: 'ready'; data: T }
  | { status: 'error'; error: Error };

// Runs the loader on mount and on reload(); results of a superseded run are ignored.
export function useRemote<T>(loader: () => Promise<T>): { state: RemoteState<T>; reload: () => void } {
  const [state, setState] = useState<RemoteState<T>>({ status: 'loading' });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let active = true;
    setState({ status: 'loading' });
    loader().then(
      (data) => {
        if (active) setState({ status: 'ready', data });
      },
      (err: unknown) => {
        if (active) setState({ status: 'error', error: err instanceof Error ? err : new Error(String(err)) });
      },
    );
    return () => {
      active = false;
    };
  }, [loader, attempt]);

  const reload = useCallback(() => setAttempt((n) => n + 1), []);
  return { state, reload };
}

export function usePublicStats() {
  return useRemote<PublicStats>(getPublicStats);
}

export function useGuestUpi() {
  return useRemote<GuestUpiInfo>(getGuestUpiInfo);
}
