import { useCallback, useState } from 'react';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { Notice } from '../../components/ui/Notice';
import { Skeleton } from '../../components/ui/Skeleton';
import { copy } from '../../content/copy';
import { useRemote } from '../guest/hooks';
import { getMyStatus } from './api';
import { PayCard } from './PayCard';
import { describeState } from './status';
import { StatusCard } from './StatusCard';

// Everything for one selected profile. Keyed by profile id in Dashboard, so state resets on switch.
export function ProfileView({ profileId }: { profileId: string }) {
  const load = useCallback(() => getMyStatus(profileId), [profileId]);
  const { state, reload } = useRemote(load);
  const [notice, setNotice] = useState<string | null>(null);

  function handleDone(text: string) {
    setNotice(text);
    reload();
  }

  if (state.status === 'loading') {
    return (
      <Card>
        <span className="visually-hidden" role="status">
          {copy.states.loading}
        </span>
        <div className="dash-skeleton">
          <Skeleton variant="line" />
          <Skeleton variant="figure" />
          <Skeleton variant="line" />
        </div>
      </Card>
    );
  }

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
      {describeState(status).showPay && <PayCard key={status.cycle_id} status={status} onDone={handleDone} />}
    </>
  );
}
