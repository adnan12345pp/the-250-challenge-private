import { useRef } from 'react';
import { useRemote } from '../guest/hooks';

// useRemote that keeps the last loaded data while a reload (new filter, page, after an action) is running,
// so a list can dim instead of flashing to a skeleton and jumping in height. The loader must be stable
// (useCallback), like for useRemote.
export function useKeptRemote<T>(loader: () => Promise<T>): {
  data: T | null;
  loading: boolean;
  error: Error | null;
  reload: () => void;
} {
  const { state, reload } = useRemote(loader);
  const kept = useRef<T | null>(null);
  if (state.status === 'ready') kept.current = state.data;
  return {
    data: kept.current,
    loading: state.status === 'loading',
    error: state.status === 'error' ? state.error : null,
    reload,
  };
}
