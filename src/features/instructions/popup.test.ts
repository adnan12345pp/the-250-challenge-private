import { describe, expect, it, vi } from 'vitest';
import guestDashboard from '../guest/GuestDashboard.tsx?raw';
import { lockScroll } from '../../lib/scrollLock';
import { openGuideDialog, type ModalDialog } from './dialogLifecycle';
import dialogSource from './InstructionsDialog.tsx?raw';
import entry from './InstructionsEntry.tsx?raw';
import lifecycle from './dialogLifecycle.ts?raw';

const sources = import.meta.glob(['../../**/*.{ts,tsx}', '!../../**/*.test.ts'], { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

// a dialog as the browser behaves: close() takes "open" away at once and the event follows later
function fakeDialog() {
  const listeners = new Set<() => void>();
  const types: string[] = [];
  const dialog = {
    open: false,
    showModal() {
      this.open = true;
    },
    close() {
      if (!this.open) return;
      this.open = false;
      setTimeout(() => {
        for (const listener of listeners) listener();
      }, 0);
    },
    addEventListener(type: 'close', listener: () => void) {
      types.push(type);
      listeners.add(listener);
    },
    removeEventListener(_type: 'close', listener: () => void) {
      listeners.delete(listener);
    },
  };
  return { dialog: dialog satisfies ModalDialog, types };
}

const later = () => new Promise((resolve) => setTimeout(resolve, 5));

function actions() {
  const unlock = vi.fn();
  return { unlock, lock: vi.fn(() => unlock), markSeen: vi.fn(), onClosed: vi.fn() };
}

describe('the popup', () => {
  it('opens modal with the page held still, and is not seen yet', async () => {
    const { dialog, types } = fakeDialog();
    const calls = actions();
    openGuideDialog(dialog, calls);
    await later();
    expect(dialog.open).toBe(true);
    expect(calls.lock).toHaveBeenCalledTimes(1);
    expect(calls.markSeen).not.toHaveBeenCalled();
    // only the close itself is watched: no cancel handling, nothing intercepted
    expect(types).toEqual(['close']);
  });

  it('counts as seen when it closes, whatever closed it', async () => {
    const { dialog } = fakeDialog();
    const calls = actions();
    openGuideDialog(dialog, calls);
    dialog.close();
    await later();
    expect(calls.markSeen).toHaveBeenCalled();
    expect(calls.onClosed).toHaveBeenCalledTimes(1);
    expect(calls.unlock).toHaveBeenCalled();
  });

  it('counts as seen when it is taken off the page while open', async () => {
    const { dialog } = fakeDialog();
    const calls = actions();
    openGuideDialog(dialog, calls)();
    await later();
    expect(dialog.open).toBe(false);
    expect(calls.markSeen).toHaveBeenCalled();
    expect(calls.unlock).toHaveBeenCalled();
  });

  it('is not marked seen by the development double-run (open, clean up, open again)', async () => {
    const { dialog } = fakeDialog();
    const calls = actions();
    openGuideDialog(dialog, calls)();
    openGuideDialog(dialog, calls);
    await later();
    expect(dialog.open).toBe(true);
    expect(calls.markSeen).not.toHaveBeenCalled();
    expect(calls.onClosed).not.toHaveBeenCalled();
  });

  it('is closed by the x, by "Close" and by a tap outside, and is labelled as a modal dialog', () => {
    expect(dialogSource).toContain('<dialog');
    expect(dialogSource).toContain('aria-modal="true"');
    expect(dialogSource).toContain('aria-labelledby={titleId}');
    expect(dialogSource.match(/onClick=\{close\}/g)?.length).toBe(2);
    expect(dialogSource).toContain('if (pressedOutside.current && event.target === event.currentTarget) close();');
    expect(dialogSource).toContain('groupsOpen={false}');
    expect(dialogSource).toContain('<div className="guide" lang={language}>');
    for (const source of [dialogSource, entry, lifecycle]) {
      expect(source).not.toMatch(/popstate|onCancel|preventDefault|history\./);
    }
  });
});

describe('the page behind', () => {
  it('is pinned where it was and put back there, once', () => {
    const style = { position: '', top: '', left: '', right: '', width: '' };
    const view = { scrollY: 320, scrollTo: vi.fn() };
    const unlock = lockScroll(view, { body: { style } });
    expect(style).toEqual({ position: 'fixed', top: '-320px', left: '0', right: '0', width: '100%' });
    unlock();
    unlock();
    expect(style).toEqual({ position: '', top: '', left: '', right: '', width: '' });
    expect(view.scrollTo.mock.calls).toEqual([[0, 320]]);
  });
});

describe('the pill on the guest Home', () => {
  it('is the first thing under the header, above the campaign and Install cards', () => {
    const main = guestDashboard.slice(guestDashboard.indexOf('<main'));
    const pill = main.indexOf('<InstructionsEntry />');
    expect(pill).toBeGreaterThan(-1);
    expect(main.indexOf('<CampaignCard />')).toBeGreaterThan(pill);
    expect(main.indexOf('<InstallCard')).toBeGreaterThan(pill);
  });

  it('shows the popup by itself only after mount and only until it was seen', () => {
    expect(entry).toContain('const [open, setOpen] = useState(false);');
    expect(entry).toContain('if (supportsModalDialog() && !instructionsStore.hasSeen()) setOpen(true);');
    expect(entry).toContain('pill.current?.focus({ preventScroll: true });');
  });

  it('is on Home only: no other screen, and nothing in the admin area, uses the popup', () => {
    const users = Object.entries(sources)
      .filter(([, source]) => source.includes('<InstructionsEntry') || source.includes('<InstructionsDialog'))
      .map(([path]) => path.split('/').pop())
      .sort();
    expect(users).toEqual(['GuestDashboard.tsx', 'InstructionsEntry.tsx']);
    for (const [path, source] of Object.entries(sources)) {
      if (path.includes('/admin/')) expect(source, path).not.toMatch(/instructions/i);
    }
  });
});
