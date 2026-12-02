import { useCallback, useEffect, useRef, useState } from 'react';
import { getPaymentHistory } from './historyApi';
import { appendPage, type PaymentHistory } from './paymentHistory';

type Loaded = { key: string; status: 'ready'; data: PaymentHistory } | { key: string; status: 'error' };

// The first page for a member and month, and "Show more". An answer is only used for the choice it was asked for,
// so one choice's entries are never shown under another's filters.
export function usePaymentHistory(profileId: string | null, month: string | null) {
  const [attempt, setAttempt] = useState(0);
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const [more, setMore] = useState<'idle' | 'loading' | 'error'>('idle');
  // the last answer of any choice: the month chooser stays on screen while the next choice loads
  const last = useRef<PaymentHistory | null>(null);
  const key = `${profileId ?? ''}|${month ?? ''}|${attempt}`;
  const current = useRef(key);
  current.current = key;

  useEffect(() => {
    let active = true;
    setMore('idle');
    getPaymentHistory(profileId, month, 0).then(
      (data) => {
        if (active) setLoaded({ key, status: 'ready', data });
      },
      () => {
        if (active) setLoaded({ key, status: 'error' });
      },
    );
    return () => {
      active = false;
    };
  }, [key, profileId, month]);

  const mine = loaded !== null && loaded.key === key ? loaded : null;
  const data = mine?.status === 'ready' ? mine.data : null;
  if (data) last.current = data;

  const loadMore = useCallback(() => {
    if (!data) return;
    const asked = key;
    setMore('loading');
    getPaymentHistory(profileId, month, data.items.length).then(
      (next) => {
        if (current.current !== asked) return;
        setLoaded({ key: asked, status: 'ready', data: appendPage(data, next) });
        setMore('idle');
      },
      () => {
        if (current.current === asked) setMore('error');
      },
    );
  }, [data, key, profileId, month]);

  return {
    data,
    lastData: last.current,
    failed: mine?.status === 'error',
    more,
    loadMore,
    retry: useCallback(() => setAttempt((n) => n + 1), []),
  };
}
