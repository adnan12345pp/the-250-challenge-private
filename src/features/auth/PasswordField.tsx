import { useEffect, useState, type ComponentProps } from 'react';
import { copy } from '../../content/copy';
import { passwordToggleView } from './passwordToggle';
import { TextField } from './TextField';

type PasswordFieldProps = Omit<ComponentProps<typeof TextField>, 'type' | 'trailing'>;

// Hand-drawn icons (no icon library in this project). Decorative: the button carries the accessible name.
function EyeIcon() {
  return (
    <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z" />
      <circle cx="12" cy="12" r="3" />
    </svg>
  );
}

function EyeOffIcon() {
  return (
    <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d="M3 3l18 18" />
      <path d="M10.6 5.1A10.9 10.9 0 0 1 12 5c6.5 0 10 7 10 7a17.6 17.6 0 0 1-3.2 4.2" />
      <path d="M6.6 6.6A17.7 17.7 0 0 0 2 12s3.5 7 10 7a10.6 10.6 0 0 0 4.4-1" />
      <path d="M9.9 9.9a3 3 0 0 0 4.2 4.2" />
    </svg>
  );
}

// A password input with an eye button. The password starts hidden, goes back to hidden when the screen is left
// (the state lives here, so it is dropped on unmount) and when the tab goes to the background. It is the same
// <input> element in both states, with the same autoComplete, so password managers keep working.
export function PasswordField(props: PasswordFieldProps) {
  const [visible, setVisible] = useState(false);
  const view = passwordToggleView(visible);

  useEffect(() => {
    if (!visible) return undefined;
    function onVisibility() {
      if (document.visibilityState === 'hidden') setVisible(false);
    }
    document.addEventListener('visibilitychange', onVisibility);
    return () => document.removeEventListener('visibilitychange', onVisibility);
  }, [visible]);

  return (
    <TextField
      {...props}
      type={view.inputType}
      trailing={
        <button
          type="button"
          className="auth-field__toggle"
          aria-label={copy.auth.common[view.label]}
          aria-pressed={view.pressed}
          // keep the caret and keyboard in the input when the button is pressed
          onMouseDown={(event) => event.preventDefault()}
          onClick={() => setVisible((current) => !current)}
        >
          {visible ? <EyeOffIcon /> : <EyeIcon />}
        </button>
      }
    />
  );
}
