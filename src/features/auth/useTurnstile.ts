import { useCallback, useEffect, useRef, useState } from 'react';
import { CAPTCHA_SLOW_MS } from './captchaStatus';

// Cloudflare Turnstile, loaded only on the pages that use it (/login, /signup) and only when a
// site key is configured. No dependency: the script is added on demand.

interface TurnstileApi {
  render: (
    container: HTMLElement,
    options: {
      sitekey: string;
      callback: (token: string) => void;
      'expired-callback': () => void;
      'error-callback': () => void;
    },
  ) => string;
  reset: (widgetId?: string) => void;
  remove: (widgetId?: string) => void;
}

declare global {
  interface Window {
    turnstile?: TurnstileApi;
  }
}

const SCRIPT_SRC = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
let scriptPromise: Promise<void> | null = null;

function loadTurnstileScript(): Promise<void> {
  if (window.turnstile) return Promise.resolve();
  if (!scriptPromise) {
    scriptPromise = new Promise<void>((resolve, reject) => {
      const script = document.createElement('script');
      script.src = SCRIPT_SRC;
      script.async = true;
      script.onload = () => resolve();
      script.onerror = () => {
        scriptPromise = null;
        script.remove(); // so a retry adds a fresh tag
        reject(new Error('Turnstile script failed to load'));
      };
      document.head.appendChild(script);
    });
  }
  return scriptPromise;
}

export interface TurnstileState {
  enabled: boolean;
  token: string | null;
  failed: boolean;
  // no token and no error after CAPTCHA_SLOW_MS: most likely blocked
  slow: boolean;
  // load the script and draw the widget again (after a failure or a block)
  retry: () => void;
  reset: () => void;
  containerRef: React.RefObject<HTMLDivElement | null>;
}

export function useTurnstile(siteKey: string | null): TurnstileState {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const widgetId = useRef<string | null>(null);
  const [token, setToken] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const [slow, setSlow] = useState(false);
  const [attempt, setAttempt] = useState(0);

  // A widget that neither answers nor fails is treated as blocked after a while.
  useEffect(() => {
    if (!siteKey || token || failed) return undefined;
    // A widget that is drawn is working, even if the visitor still has to tick it. Turnstile puts its frame in a
    // closed shadow root, so look for any child element of the slot instead of an iframe.
    const timer = window.setTimeout(() => {
      if ((containerRef.current?.childElementCount ?? 0) === 0) setSlow(true);
    }, CAPTCHA_SLOW_MS);
    return () => window.clearTimeout(timer);
  }, [siteKey, token, failed, attempt]);

  useEffect(() => {
    if (!siteKey) return;
    let active = true;
    loadTurnstileScript().then(
      () => {
        const container = containerRef.current;
        if (!active || !container || !window.turnstile) return;
        widgetId.current = window.turnstile.render(container, {
          sitekey: siteKey,
          callback: (value) => {
            setFailed(false);
            setSlow(false);
            setToken(value);
          },
          'expired-callback': () => setToken(null),
          'error-callback': () => {
            setToken(null);
            setFailed(true);
          },
        });
      },
      () => {
        if (active) setFailed(true);
      },
    );
    return () => {
      active = false;
      if (widgetId.current && window.turnstile) window.turnstile.remove(widgetId.current);
      widgetId.current = null;
    };
  }, [siteKey, attempt]);

  // Tokens are single use: call after every attempt.
  const reset = useCallback(() => {
    setToken(null);
    if (widgetId.current && window.turnstile) window.turnstile.reset(widgetId.current);
  }, []);

  const retry = useCallback(() => {
    setToken(null);
    setFailed(false);
    setSlow(false);
    setAttempt((n) => n + 1);
  }, []);

  return { enabled: siteKey !== null, token, failed, slow, retry, reset, containerRef };
}
