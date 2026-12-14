import { useEffect, useId, useRef, useState } from 'react';
import { CircleInfoIcon } from '../../components/ui/icons';
import { copy } from '../../content/copy';

/**
 * Info icon button and auto-opened tooltip under the registration mobile number hint.
 * Opens by default when the registration form renders, toggles on button tap, and closes on outside tap or Escape.
 */
export function PhoneVerifyNote() {
  const [open, setOpen] = useState(true);
  const bubbleId = useId();
  const wrapperRef = useRef<HTMLSpanElement>(null);

  useEffect(() => {
    if (!open) return undefined;

    function handlePointerDown(event: PointerEvent) {
      if (wrapperRef.current && !wrapperRef.current.contains(event.target as Node)) {
        setOpen(false);
      }
    }

    function handleKeyDown(event: KeyboardEvent) {
      if (event.key === 'Escape') {
        setOpen(false);
      }
    }

    document.addEventListener('pointerdown', handlePointerDown);
    document.addEventListener('keydown', handleKeyDown);
    return () => {
      document.removeEventListener('pointerdown', handlePointerDown);
      document.removeEventListener('keydown', handleKeyDown);
    };
  }, [open]);

  return (
    <span ref={wrapperRef} className="auth-field__info-wrap">
      <button
        type="button"
        className="auth-field__info-btn"
        aria-expanded={open}
        aria-controls={bubbleId}
        aria-label={copy.auth.signup.phoneInfoLabel}
        onClick={() => setOpen((current) => !current)}
      >
        <CircleInfoIcon size={18} />
      </button>
      <div
        id={bubbleId}
        role="note"
        aria-hidden={!open}
        className={open ? 'auth-field__info-popover auth-field__info-popover--open' : 'auth-field__info-popover'}
      >
        {copy.auth.signup.phoneInfoText}
      </div>
    </span>
  );
}
