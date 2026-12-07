import { beforeEach, describe, expect, it, vi } from 'vitest';
import { copy } from '../../content/copy';
import main from '../../main.tsx?raw';
import loginPage from '../auth/LoginPage.tsx?raw';
import guestDashboard from '../guest/GuestDashboard.tsx?raw';
import aboutPage from '../info/AboutPage.tsx?raw';
import settings from '../settings/Settings.tsx?raw';
import card from './InstallCard.tsx?raw';

const adminSources = import.meta.glob('../admin/**/*.tsx', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

// A fresh store for every test, with a window that records the listeners.
async function startStore() {
  vi.resetModules();
  const store = await import('./installStore');
  const handlers = new Map<string, (event: Event) => void>();
  store.listenForInstall({ addEventListener: (name: string, handler: unknown) => void handlers.set(name, handler as (event: Event) => void) } as Window);
  const fire = (name: string, event: object = {}) => handlers.get(name)?.(event as Event);
  return { store, fire };
}

describe('install store', () => {
  beforeEach(() => vi.unstubAllGlobals());

  it('holds back the browser banner and uses the offer only once', async () => {
    const { store, fire } = await startStore();
    const offer = { preventDefault: vi.fn(), prompt: vi.fn().mockResolvedValue(undefined) };
    expect(store.getInstallState().canPrompt).toBe(false);
    fire('beforeinstallprompt', offer);
    expect(offer.preventDefault).toHaveBeenCalled();
    expect(store.getInstallState().canPrompt).toBe(true);
    await Promise.all([store.promptInstall(), store.promptInstall()]);
    await store.promptInstall();
    expect(offer.prompt).toHaveBeenCalledTimes(1);
    expect(store.getInstallState().canPrompt).toBe(false);
  });

  it('does not fail when the browser refuses to show its dialog', async () => {
    const { store, fire } = await startStore();
    fire('beforeinstallprompt', { preventDefault: () => {}, prompt: () => Promise.reject(new Error('no')) });
    await expect(store.promptInstall()).resolves.toBeUndefined();
  });

  it('notes that the app was installed, and tells its subscribers', async () => {
    const { store, fire } = await startStore();
    const listener = vi.fn();
    store.subscribeInstall(listener);
    fire('appinstalled');
    expect(store.getInstallState()).toMatchObject({ installed: true, canPrompt: false });
    expect(listener).toHaveBeenCalled();
  });

  it('keeps the card closed for this visit when nothing can be stored', async () => {
    vi.stubGlobal('window', {
      get localStorage(): Storage {
        throw new Error('SecurityError');
      },
    });
    const { store } = await startStore();
    expect(store.getInstallState().dismissed).toBe(false);
    expect(() => store.dismissInstall()).not.toThrow();
    expect(store.getInstallState().dismissed).toBe(true);
  });

  it('remembers a stored dismissal at the next start', async () => {
    const data = new Map<string, string>();
    vi.stubGlobal('window', { localStorage: { getItem: (k: string) => data.get(k) ?? null, setItem: (k: string, v: string) => void data.set(k, v) } });
    (await startStore()).store.dismissInstall();
    expect((await startStore()).store.getInstallState().dismissed).toBe(true);
  });
});

describe('the Install app card is wired', () => {
  it('listens before anything is drawn', () => {
    expect(main.indexOf('listenForInstall();')).toBeGreaterThan(-1);
    expect(main.indexOf('listenForInstall();')).toBeLessThan(main.indexOf('createRoot(rootElement)'));
  });

  it('is the closable card on Home and Log in, and the plain card on About and Settings', () => {
    expect(guestDashboard).toContain('<InstallCard placement="quick" />');
    expect(loginPage).toContain('<InstallCard placement="quick" />');
    expect(aboutPage).toContain('<InstallCard placement="full" />');
    expect(settings).toContain('<InstallCard placement="full" />');
  });

  it('is not on the admin screens', () => {
    expect(Object.keys(adminSources).length).toBeGreaterThan(0);
    for (const [file, source] of Object.entries(adminSources)) expect(source, file).not.toContain('InstallCard');
  });

  it('closes only the compact card, and shows the app icon', () => {
    expect(card).toContain("placement === 'quick' && dismissed");
    expect(card).toContain('src="/icons/icon-192.png"');
  });

  it('says on the privacy page that closing it is remembered on the device', () => {
    const text = copy.pages.privacy.sections.flatMap((section) => section.paragraphs).join(' ');
    expect(text).toContain('remembers that for 14 days');
  });
});
