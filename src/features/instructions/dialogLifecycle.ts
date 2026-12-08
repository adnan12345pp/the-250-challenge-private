// Opening and closing the guide popup (a native modal <dialog>), apart from React so it can be tested.
// The guide counts as seen whenever the dialog closes, however it closes: only the dialog's own "close" event and its
// removal are watched. Nothing is intercepted.

export interface ModalDialog {
  readonly open: boolean;
  showModal(): void;
  close(): void;
  addEventListener(type: 'close', listener: () => void): void;
  removeEventListener(type: 'close', listener: () => void): void;
}

export interface GuideDialogActions {
  lock: () => () => void; // holds the page behind still, returns the release
  markSeen: () => void;
  onClosed: () => void; // the dialog closed while still on the page
}

export const supportsModalDialog = (): boolean =>
  typeof HTMLDialogElement !== 'undefined' && typeof HTMLDialogElement.prototype.showModal === 'function';

// Shows the dialog. Returns the clean-up for when it is taken off the page.
export function openGuideDialog(dialog: ModalDialog, { lock, markSeen, onClosed }: GuideDialogActions): () => void {
  const unlock = lock();
  const handleClose = () => {
    if (dialog.open) return; // the late event of an earlier run; it is open again
    unlock();
    markSeen();
    onClosed();
  };
  dialog.addEventListener('close', handleClose);
  dialog.showModal();
  return () => {
    dialog.removeEventListener('close', handleClose);
    if (dialog.open) dialog.close();
    unlock();
    // Taken off the page: that is a close too. React's development double-run opens it again straight away, so decide
    // a moment later.
    queueMicrotask(() => {
      if (!dialog.open) markSeen();
    });
  };
}
