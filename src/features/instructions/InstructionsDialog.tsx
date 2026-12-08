import { useEffect, useId, useRef } from 'react';
import { guideContent } from '../../content/instructions';
import { lockScroll } from '../../lib/scrollLock';
import { openGuideDialog } from './dialogLifecycle';
import { InstructionsContent } from './InstructionsContent';
import { instructionsStore } from './instructionsStore';
import { LanguageToggle } from './LanguageToggle';
import { useGuideLanguage } from './useGuideLanguage';
import './instructions.css';

// The guide as a centred popup: a fixed bar (language, x) and the text scrolling under it. Esc, the x, "Close" and a
// tap outside close it. Rendered only while open.
export function InstructionsDialog({ onClosed }: { onClosed: () => void }) {
  const ref = useRef<HTMLDialogElement>(null);
  const closed = useRef(onClosed);
  const scroller = useRef<HTMLDivElement>(null);
  const pressedOutside = useRef(false);
  const titleId = useId();
  const language = useGuideLanguage();
  const content = guideContent[language];

  useEffect(() => {
    closed.current = onClosed;
  }, [onClosed]);

  useEffect(() => {
    if (!ref.current) return undefined;
    const release = openGuideDialog(ref.current, {
      lock: () => lockScroll(window, document),
      markSeen: instructionsStore.markSeen,
      onClosed: () => closed.current(),
    });
    // start on the text: the browser would pick the first button, which looks like the chosen language
    scroller.current?.focus({ preventScroll: true });
    return release;
  }, []);

  const close = () => ref.current?.close();

  return (
    <dialog
      ref={ref}
      className="guide-dialog"
      aria-modal="true"
      aria-labelledby={titleId}
      // a tap on the dimmed area lands on the dialog element itself; a drag that only ends there does not count
      onPointerDown={(event) => {
        pressedOutside.current = event.target === event.currentTarget;
      }}
      onClick={(event) => {
        if (pressedOutside.current && event.target === event.currentTarget) close();
      }}
    >
      <div className="guide-dialog__bar">
        <LanguageToggle />
        <button type="button" className="guide-dialog__x" aria-label={content.close} onClick={close}>
          <span aria-hidden="true">×</span>
        </button>
      </div>
      <div ref={scroller} className="guide-dialog__scroll" tabIndex={-1}>
        <div className="guide" lang={language}>
          <InstructionsContent content={content} titleId={titleId} groupsOpen={false} />
          <button type="button" className="btn btn--primary btn--block guide-dialog__close" onClick={close}>
            {content.close}
          </button>
        </div>
      </div>
    </dialog>
  );
}
