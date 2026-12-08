import { useEffect, useRef, useState } from 'react';
import { useNavigate } from 'react-router';
import { CircleAlertIcon } from '../../components/ui/icons';
import { copy } from '../../content/copy';
import { supportsModalDialog } from './dialogLifecycle';
import { InstructionsDialog } from './InstructionsDialog';
import { instructionsStore } from './instructionsStore';
import './instructions.css';

// On the guest Home only: the "Instructions" pill, and the popup it opens. The popup also opens by itself on the first
// visit. On a browser without modal dialogs there is no popup and the pill opens the page.
export function InstructionsEntry() {
  const [open, setOpen] = useState(false);
  const pill = useRef<HTMLButtonElement>(null);
  const navigate = useNavigate();

  // after the page is drawn
  useEffect(() => {
    if (supportsModalDialog() && !instructionsStore.hasSeen()) setOpen(true);
  }, []);

  return (
    <>
      <button
        ref={pill}
        type="button"
        className="guide-pill"
        aria-haspopup="dialog"
        onClick={() => (supportsModalDialog() ? setOpen(true) : void navigate('/instructions'))}
      >
        <CircleAlertIcon size={18} />
        <span>{copy.instructions.title}</span>
      </button>
      {open && (
        <InstructionsDialog
          onClosed={() => {
            setOpen(false);
            pill.current?.focus({ preventScroll: true });
          }}
        />
      )}
    </>
  );
}
