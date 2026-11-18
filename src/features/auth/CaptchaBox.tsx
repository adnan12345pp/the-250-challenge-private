import { copy } from '../../content/copy';
import type { TurnstileState } from './useTurnstile';

// Renders the Turnstile widget slot. Nothing is shown when no site key is configured.
export function CaptchaBox({ captcha }: { captcha: TurnstileState }) {
  if (!captcha.enabled) return null;
  return (
    <div className="auth-captcha">
      <div ref={captcha.containerRef} />
      {captcha.failed && <p className="auth-field__error">{copy.auth.common.captchaUnavailable}</p>}
      {!captcha.failed && !captcha.token && <p className="auth-field__hint">{copy.auth.common.captchaHint}</p>}
    </div>
  );
}
