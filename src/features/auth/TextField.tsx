import { useId, type InputHTMLAttributes, type ReactNode } from 'react';

interface TextFieldProps extends Omit<InputHTMLAttributes<HTMLInputElement>, 'id' | 'className'> {
  label: string;
  hint?: string;
  // an optional control placed at the right end of the hint line (for example the registration phone note icon)
  hintAction?: ReactNode;
  error?: string | null;
  // a small control placed inside the right end of the input (for example the show/hide password button)
  trailing?: ReactNode;
  // a short chip beside the label, for example "Recommended"
  badge?: string;
}

export function TextField({ label, hint, hintAction, error, trailing, badge, ...inputProps }: TextFieldProps) {
  const id = useId();
  const hintId = `${id}-hint`;
  const errorId = `${id}-error`;
  const badgeId = `${id}-badge`;
  const describedBy =
    [badge ? badgeId : null, hint ? hintId : null, error ? errorId : null].filter(Boolean).join(' ') || undefined;

  const labelElement = (
    <label className="auth-field__label" htmlFor={id}>
      {label}
    </label>
  );

  return (
    <div className="auth-field">
      {badge ? (
        <div className="auth-field__label-row">
          {labelElement}
          <span id={badgeId} className="auth-field__badge">
            {badge}
          </span>
        </div>
      ) : (
        labelElement
      )}
      <div className="auth-field__control">
        <input
          id={id}
          className={trailing ? 'auth-field__input auth-field__input--with-trailing' : 'auth-field__input'}
          aria-invalid={error ? true : undefined}
          aria-describedby={describedBy}
          {...inputProps}
        />
        {trailing}
      </div>
      {(hint || hintAction) &&
        (hintAction ? (
          <div className="auth-field__hint-row">
            {hint && (
              <p id={hintId} className="auth-field__hint">
                {hint}
              </p>
            )}
            {hintAction}
          </div>
        ) : (
          <p id={hintId} className="auth-field__hint">
            {hint}
          </p>
        ))}
      <p id={errorId} className="auth-field__error" aria-live="polite">
        {error}
      </p>
    </div>
  );
}
