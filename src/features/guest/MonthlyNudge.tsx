import { useEffect, useState } from 'react';
import { Link } from 'react-router';
import { SIGNUP_PATH } from '../../app/paths';
import { copy } from '../../content/copy';

// as long as the open and close transition (guest.css, .nudge)
const CLOSE_MS = 200;

interface MonthlyNudgeProps {
  open: boolean;
  onDismiss: () => void;
}

// A quiet inline invitation under the amount, never a popup. The live region is always there, so the text is announced
// when it appears; the box inside opens and closes by height and opacity and is removed once closed. It never takes
// focus and blocks nothing.
export function MonthlyNudge({ open, onDismiss }: MonthlyNudgeProps) {
  const [present, setPresent] = useState(open);

  useEffect(() => {
    if (open) {
      setPresent(true);
      return undefined;
    }
    const id = window.setTimeout(() => setPresent(false), CLOSE_MS);
    return () => window.clearTimeout(id);
  }, [open]);

  return (
    <div className={open ? 'nudge nudge--open' : 'nudge'} aria-live="polite">
      <div className="nudge__clip">
        {(open || present) && (
          <div className="nudge__box">
            <div className="nudge__content">
              <p className="nudge__text">{copy.guest.nudge.text}</p>
              <Link className="nudge__link" to={SIGNUP_PATH}>
                {copy.guest.nudge.link}
              </Link>
            </div>
            <button type="button" className="nudge__dismiss" aria-label={copy.guest.nudge.dismiss} onClick={onDismiss}>
              <span aria-hidden="true">×</span>
            </button>
          </div>
        )}
      </div>
    </div>
  );
}
