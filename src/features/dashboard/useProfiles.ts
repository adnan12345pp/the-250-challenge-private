import { useCallback, useRef } from 'react';
import { useSearchParams } from 'react-router';
import { useAuth } from '../auth/useAuth';
import { useRemote } from '../guest/hooks';
import { listMyProfiles } from './api';
import { pickProfile, type ProfileSummary } from './status';

// The signed-in login's donor profiles and the selected one (`?p=<id>`, nothing is stored).
// Shared by the dashboard and the settings screens so they keep the same selection.
//
// `profiles` keeps the last loaded list while a reload is running (`hasData`), so a screen can refresh the list
// (for example after a deactivation) without unmounting what is on screen.
export function useProfiles() {
  const auth = useAuth();
  const userId = auth.user?.id ?? '';
  const [params, setParams] = useSearchParams();

  const load = useCallback(() => listMyProfiles(userId), [userId]);
  const { state, reload } = useRemote(load);

  const kept = useRef<readonly ProfileSummary[] | null>(null);
  if (state.status === 'ready') kept.current = state.data;
  const profiles: readonly ProfileSummary[] = state.status === 'ready' ? state.data : (kept.current ?? []);
  const hasData = state.status === 'ready' || kept.current !== null;

  const selectedId = pickProfile(profiles, params.get('p'));
  const select = useCallback((id: string) => setParams({ p: id }, { replace: true }), [setParams]);

  return { auth, state, reload, profiles, hasData, selectedId, select };
}
