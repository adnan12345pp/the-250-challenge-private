// What the page knows about installing, kept outside React: the browser's offer can arrive before any screen is drawn.
import { readDismissed, writeDismissed } from '../../lib/install';

// Not in the TypeScript DOM types.
interface BeforeInstallPromptEvent extends Event {
  prompt(): Promise<unknown>;
}

export interface InstallState {
  canPrompt: boolean;
  installed: boolean;
  dismissed: boolean;
}

const storage = () => window.localStorage;
let offer: BeforeInstallPromptEvent | null = null;
let state: InstallState = { canPrompt: false, installed: false, dismissed: false };
const listeners = new Set<() => void>();

function set(change: Partial<InstallState>) {
  state = { ...state, ...change };
  for (const listener of listeners) listener();
}

export const getInstallState = (): InstallState => state;

export function subscribeInstall(listener: () => void): () => void {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

// Called once at startup (main.tsx).
export function listenForInstall(target: Pick<Window, 'addEventListener'> = window): void {
  set({ dismissed: readDismissed(storage, Date.now()) });
  target.addEventListener('beforeinstallprompt', (event) => {
    event.preventDefault(); // no browser banner of its own: the card has the button
    offer = event as BeforeInstallPromptEvent;
    set({ canPrompt: true });
  });
  target.addEventListener('appinstalled', () => {
    offer = null;
    set({ canPrompt: false, installed: true });
  });
}

// The browser's offer can be used once. It may offer again later.
export async function promptInstall(): Promise<void> {
  const event = offer;
  if (!event) return;
  offer = null;
  try {
    await event.prompt();
  } catch {
    // nothing to tell the visitor: the card changes to what is still possible
  }
  set({ canPrompt: offer !== null });
}

export function dismissInstall(): void {
  writeDismissed(storage, Date.now());
  set({ dismissed: true });
}
