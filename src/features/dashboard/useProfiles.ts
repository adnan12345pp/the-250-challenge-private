import { useCallback } from 'react';
import { useSearchParams } from 'react-router';
import { useAuth } from '../auth/useAuth';
import { useRemote } from '../guest/hooks';
import { listMyProfiles } from './api';
import { pickProfile, type ProfileSummary } from './status';

// The signed-in login's donor profiles and the selected one (`?p=<id>`, nothing is stored).
// Shared by the dashboard and the settings screen so both keep the same selection.
export function useProfiles() {
  const auth = useAuth();
  const userId = auth.user?.id ?? '';
  const [params, setParams] = useSearchParams();

  const load = useCallback(() => listMyProfiles(userId), [userId]);
  const { state, reload } = useRemote(load);

  const profiles: readonly ProfileSummary[] = state.status === 'ready' ? state.data : [];
  const selectedId = pickProfile(profiles, params.get('p'));
  const select = useCallback((id: string) => setParams({ p: id }, { replace: true }), [setParams]);

  return { auth, state, reload, profiles, selectedId, select };
}
