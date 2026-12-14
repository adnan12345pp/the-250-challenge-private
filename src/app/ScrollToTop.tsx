import { useLayoutEffect } from 'react';
import { useLocation } from 'react-router';

interface ScrollWindow {
  scrollTo: (options: ScrollToOptions) => void;
}

interface ScrollDoc {
  getElementById: (id: string) => Pick<HTMLElement, 'scrollIntoView'> | null;
}

/**
 * Scroll to top on route pathname changes unless a URL hash targets an anchor.
 * If the hash element is already in the DOM, scroll it into view; otherwise leave
 * async anchor handlers (such as Settings `#shares`) to scroll once loaded.
 */
export function applyRouteScroll(hash: string, win: ScrollWindow = window, doc: ScrollDoc = document): void {
  if (hash) {
    const rawId = hash.slice(1);
    let id = rawId;
    try {
      id = decodeURIComponent(rawId);
    } catch {
      // keep raw fragment if malformed percent-encoding appears
    }
    const target = id ? doc.getElementById(id) : null;
    if (target) target.scrollIntoView();
    return;
  }
  win.scrollTo({ top: 0, left: 0, behavior: 'instant' });
}

/** Resets window scroll position on route navigation when no hash anchor is targeted. */
export function ScrollToTop() {
  const { pathname, hash } = useLocation();

  useLayoutEffect(() => {
    applyRouteScroll(hash);
  }, [pathname, hash]);

  return null;
}
