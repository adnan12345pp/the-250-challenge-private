import { useSyncExternalStore } from 'react';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { installVariant, isStandalone, type InstallPlacement } from '../../lib/install';
import { dismissInstall, getInstallState, promptInstall, subscribeInstall } from './installStore';
import './install.css';

// "Install app": compact and closable on Home and Log in, a plain card on About and Settings. Never shown once
// the app is installed or opened as the app.
export function InstallCard({ placement }: { placement: InstallPlacement }) {
  const { canPrompt, installed, dismissed } = useSyncExternalStore(subscribeInstall, getInstallState);
  const variant = installVariant({
    userAgent: navigator.userAgent,
    maxTouchPoints: navigator.maxTouchPoints,
    standalone: isStandalone(window),
    installed,
    canPrompt,
    placement,
  });
  if (variant === 'hidden' || (placement === 'quick' && dismissed)) return null;

  const text = {
    prompt: copy.install.body,
    ios: copy.install.iosHint,
    menu: copy.install.menuHint,
    openInBrowser: copy.install.openInBrowser,
  }[variant];

  return (
    <Card className={`install-card install-card--${placement}`} aria-labelledby="install-title">
      <img className="install-card__icon" src="/icons/icon-192.png" alt="" width="48" height="48" />
      <div className="install-card__body">
        <h2 id="install-title" className="install-card__title">
          {copy.install.title}
        </h2>
        <p className="install-card__text">{text}</p>
        {variant === 'prompt' && (
          <button type="button" className="btn btn--primary install-card__button" onClick={() => void promptInstall()}>
            {copy.install.button}
          </button>
        )}
      </div>
      {placement === 'quick' && (
        <button type="button" className="install-card__close" aria-label={copy.install.close} onClick={dismissInstall}>
          <span aria-hidden="true">×</span>
        </button>
      )}
    </Card>
  );
}
