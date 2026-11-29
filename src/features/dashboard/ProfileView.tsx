import { useCallback, useState, type ReactNode } from 'react';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { copy } from '../../content/copy';
import { useRemote } from '../guest/hooks';
import { getMyStatus } from './api';
import { PayCard } from './PayCard';
import { describeState } from './status';
import { StatusCard } from './StatusCard';
import { StatusSkeleton } from './StatusSkeleton';

// Everything for one selected profile. Keyed by profile id in Dashboard, so state resets on switch.
// `between` (the campaign stats) sits under the status card and above the pay card. It is drawn only once the status
// card is: the status card's height depends on its notices (none for an unpaid month, one or more otherwise) while its
// skeleton is one fixed height, so stats drawn under the skeleton would jump up or down when the status arrives.
export function ProfileView({ profileId, between = null }: { profileId: string; between?: ReactNode }) {
  const load = useCallback(() => getMyStatus(profileId), [profileId]);
  const { state, reload } = useRemote(load);
  const [notice, setNotice] = useState<string | null>(null);

  function handleDone(text: string) {
    setNotice(text);
    reload();
  }

  if (state.status === 'loading') return <StatusSkeleton />;

  if (state.status === 'error') {
    return (
      <Card>
        <ErrorState message={copy.states.error} onRetry={reload} />
      </Card>
    );
  }

  const status = state.data;
  return (
    <>
      {notice && <Notice>{notice}</Notice>}
      <StatusCard status={status} />
      {between}
      {describeState(status).showPay && <PayCard key={status.cycle_id} status={status} onDone={handleDone} />}
    </>
  );
}
