import { TextWithOfficePhones } from '../../components/ui/TextWithOfficePhones';
import { copy } from '../../content/copy';
import { captchaView, needsHelp } from './captchaStatus';
import type { TurnstileState } from './useTurnstile';

// Renders the Turnstile widget slot. Nothing is shown when no site key is configured. When the check cannot load
// (blocked script, content blocker, network) or never appears, it says so, tells the visitor what to try and
// offers a retry; the form stays disabled until a token exists.
export function CaptchaBox({ captcha }: { captcha: TurnstileState }) {
  const view = captchaView(captcha);
  if (view === 'hidden') return null;
  return (
    <div className="auth-captcha">
      {/* the widget's slot: same on Login and Signup, with a fixed minimum height (the default widget is always visible) */}
      <div ref={captcha.containerRef} className="auth-captcha__slot" />
      {view === 'failed' && (
        <p className="auth-field__error" role="alert">
          {copy.auth.common.captchaUnavailable}
        </p>
      )}
      {view === 'slow' && (
        <p className="auth-field__error" role="alert">
          {copy.auth.common.captchaSlow}
        </p>
      )}
      {view === 'waiting' && <p className="auth-field__hint">{copy.auth.common.captchaHint}</p>}
      {needsHelp(view) && (
        <>
          <p className="auth-field__hint">
            <TextWithOfficePhones text={copy.auth.common.captchaHelp} />
          </p>
          <button type="button" className="btn btn--secondary btn--block" onClick={captcha.retry}>
            {copy.auth.common.captchaRetry}
          </button>
        </>
      )}
    </div>
  );
}
