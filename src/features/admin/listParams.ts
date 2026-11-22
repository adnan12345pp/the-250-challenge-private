import { useCallback, useEffect, useState } from 'react';
import { useSearchParams } from 'react-router';
import { parsePage } from './queue';

// Filters, search text and page of an admin list live in the URL (so refresh and back work). Typing in the search
// box updates the URL after a short pause and goes back to page 1. `onChange` runs whenever the filters change
// (the payments page clears its bulk selection there).
export function useListParams(onChange?: () => void) {
  const [params, setParams] = useSearchParams();
  const search = params.get('q') ?? '';
  const page = parsePage(params.get('page'));
  const [text, setText] = useState(search);

  const update = useCallback(
    (patch: Record<string, string | null>) => {
      const next = new URLSearchParams(params);
      for (const [key, value] of Object.entries(patch)) {
        if (value === null || value === '') next.delete(key);
        else next.set(key, value);
      }
      setParams(next, { replace: true });
      onChange?.();
    },
    [params, setParams, onChange],
  );

  useEffect(() => {
    if (text === search) return undefined;
    const timer = window.setTimeout(() => update({ q: text.trim() === '' ? null : text.trim(), page: null }), 300);
    return () => window.clearTimeout(timer);
  }, [text, search, update]);

  return { params, search, page, text, setText, update };
}
