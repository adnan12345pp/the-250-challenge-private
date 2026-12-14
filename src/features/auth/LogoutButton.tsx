import { useEffect, useId, useRef, useState } from 'react';
import { useNavigate } from 'react-router';
import { copy } from '../../content/copy';
import { lockScroll } from '../../lib/scrollLock';
import '../../components/ui/ui.css';
import { useAuth } from './useAuth';

function supportsModalDialog(): boolean {
  return typeof HTMLDialogElement !== 'undefined' && typeof HTMLDialogElement.prototype.showModal === 'function';
}

interface LogoutConfirmDialogProps {
  onCancel: () => void;
  onConfirm: () => void;
}

function LogoutConfirmDialog({ onCancel, onConfirm }: LogoutConfirmDialogProps) {
  const ref = useRef<HTMLDialogElement>(null);
  const cancelRef = useRef<HTMLButtonElement>(null);
  const onCancelRef = useRef(onCancel);
  const unlockRef = useRef<() => void>(() => {});
  const pressedOutside = useRef(false);
  const titleId = useId();
  const bodyId = useId();

  useEffect(() => {
    onCancelRef.current = onCancel;
  }, [onCancel]);

  useEffect(() => {
    const dialog = ref.current;
    if (!dialog) return undefined;
    const unlock = lockScroll(window, document);
    unlockRef.current = unlock;
    const handleClose = () => {
      if (dialog.open) return;
      unlock();
      onCancelRef.current();
    };
    dialog.addEventListener('close', handleClose);
    dialog.showModal();
    cancelRef.current?.focus({ preventScroll: true });
    return () => {
      dialog.removeEventListener('close', handleClose);
      if (dialog.open) dialog.close();
      unlock();
    };
  }, []);

  const close = () => ref.current?.close();

  function confirm() {
    // Release scroll lock synchronously before navigating so unlock() does not restore the old page's scroll position.
    if (ref.current?.open) ref.current.close();
    unlockRef.current();
    onConfirm();
  }

  return (
    <dialog
      ref={ref}
      className="confirm-dialog"
      aria-modal="true"
      aria-labelledby={titleId}
      aria-describedby={bodyId}
      onPointerDown={(event) => {
        pressedOutside.current = event.target === event.currentTarget;
      }}
      onClick={(event) => {
        if (pressedOutside.current && event.target === event.currentTarget) close();
      }}
    >
      <h2 id={titleId} className="confirm-dialog__title">
        {copy.auth.common.logoutConfirmTitle}
      </h2>
      <p id={bodyId} className="confirm-dialog__body">
        {copy.auth.common.logoutConfirmBody}
      </p>
      <div className="confirm-dialog__actions">
        <button ref={cancelRef} type="button" className="btn btn--secondary" onClick={close}>
          {copy.auth.common.logoutConfirmCancel}
        </button>
        <button type="button" className="btn btn--danger-solid" onClick={confirm}>
          {copy.auth.common.logoutConfirmYes}
        </button>
      </div>
    </dialog>
  );
}

// Signing out lands on the public guest home and asks for confirmation first. The page is replaced first, then the
// session ends: the other way round the route guards would see "signed out" while still on a protected page and send
// the visitor to /login. Protected URLs stay protected (Back or a typed address reaches the guard, which redirects a
// signed-out visitor to /login). `danger` is the centred red button on Settings; everywhere else it is a normal
// secondary button.
export function LogoutButton({ danger = false }: { danger?: boolean }) {
  const { signOut } = useAuth();
  const navigate = useNavigate();
  const triggerRef = useRef<HTMLButtonElement>(null);
  const [confirmOpen, setConfirmOpen] = useState(false);

  async function performLogout() {
    setConfirmOpen(false);
    void navigate('/home', { replace: true });
    await signOut();
  }

  function handleTriggerClick() {
    if (supportsModalDialog()) {
      setConfirmOpen(true);
    } else if (window.confirm(copy.auth.common.logoutConfirmBody)) {
      void performLogout();
    }
  }

  return (
    <>
      <button
        ref={triggerRef}
        type="button"
        className={danger ? 'btn btn--danger settings-logout' : 'btn btn--secondary'}
        onClick={handleTriggerClick}
      >
        {copy.auth.common.logout}
      </button>
      {confirmOpen && (
        <LogoutConfirmDialog
          onCancel={() => {
            setConfirmOpen(false);
            triggerRef.current?.focus({ preventScroll: true });
          }}
          onConfirm={() => void performLogout()}
        />
      )}
    </>
  );
}
