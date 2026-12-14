import { describe, expect, it, vi } from 'vitest';
import router from './router.tsx?raw';
import scrollToTopSource from './ScrollToTop.tsx?raw';
import { applyRouteScroll } from './ScrollToTop';

describe('applyRouteScroll', () => {
  it('scrolls immediately to the top when there is no hash', () => {
    const scrollTo = vi.fn();
    const getElementById = vi.fn(() => null);
    applyRouteScroll('', { scrollTo }, { getElementById });
    expect(scrollTo).toHaveBeenCalledWith({ top: 0, left: 0, behavior: 'instant' });
    expect(getElementById).not.toHaveBeenCalled();
  });

  it('scrolls to the anchor element when a hash matches an existing element and never forces top', () => {
    const scrollTo = vi.fn();
    const scrollIntoView = vi.fn();
    const getElementById = vi.fn((id: string) => (id === 'section' ? { scrollIntoView } : null));
    applyRouteScroll('#section', { scrollTo }, { getElementById });
    expect(getElementById).toHaveBeenCalledWith('section');
    expect(scrollIntoView).toHaveBeenCalledTimes(1);
    expect(scrollTo).not.toHaveBeenCalled();
  });

  it('leaves async hash targets (like #shares before data loads) alone without forcing top', () => {
    const scrollTo = vi.fn();
    const getElementById = vi.fn(() => null);
    applyRouteScroll('#shares', { scrollTo }, { getElementById });
    expect(getElementById).toHaveBeenCalledWith('shares');
    expect(scrollTo).not.toHaveBeenCalled();
  });

  it('decodes encoded hash ids and handles malformed percent-encoding safely', () => {
    const scrollTo = vi.fn();
    const scrollIntoView = vi.fn();
    const getElementById = vi.fn((id: string) => (id === 'my section' ? { scrollIntoView } : null));
    applyRouteScroll('#my%20section', { scrollTo }, { getElementById });
    expect(scrollIntoView).toHaveBeenCalledTimes(1);
    expect(() => applyRouteScroll('#%E0%A4%A', { scrollTo }, { getElementById: () => null })).not.toThrow();
    expect(scrollTo).not.toHaveBeenCalled();
  });
});

// No DOM test setup in this project: the router wiring is guarded by reading the source.
describe('ScrollToTop router wiring', () => {
  it('listens to pathname and hash changes and mounts at the root layout above all routes', () => {
    expect(scrollToTopSource).toContain('const { pathname, hash } = useLocation();');
    expect(scrollToTopSource).toContain('}, [pathname, hash]);');
    expect(router).toContain('<ScrollToTop />');
    expect(router).toContain('<Outlet />');
    expect(router).toContain('element: <RootLayout />');
  });
});
