import { useCallback, useEffect, useRef, useState } from 'react';
import {
  CAPTCHA_SLOW_MS,
  INITIAL_CAPTCHA_STATE,
  captchaReduce,
  safeErrorCode,
  slowClockRunning,
  type CaptchaEvent,
  type CaptchaState,
} from './captchaStatus';

// Cloudflare Turnstile, loaded only on the pages that use it (/login, /signup) and only when a
// site key is configured. No dependency: the script is added on demand.
//
// The widget is drawn into whatever container the page gives (a callback ref stores it in state), so a container that
// appears LATER (Signup shows the form only after the campaign stats arrive) or comes back after the form was
// unmounted (stats reload) gets its widget as soon as it exists. One widget at a time.

interface TurnstileApi {
  render: (
    container: HTMLElement,
    options: {
      sitekey: string;
      callback: (token: string) => void;
      'expired-callback': () => void;
      'error-callback': (code?: unknown) => void;
      'timeout-callback': () => void;
      'refresh-expired': 'auto' | 'manual' | 'never';
      'refresh-timeout': 'auto' | 'manual' | 'never';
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
  // still no token 30 s after a widget started to render (a soft notice: the widget keeps waiting)
  slow: boolean;
  // draw the widget again from scratch (the visitor pressed "Try the security check again")
  retry: () => void;
  // the token is single use: call after every attempt
  reset: () => void;
  // a CALLBACK ref for the widget's container element
  containerRef: (node: HTMLDivElement | null) => void;
}

export function useTurnstile(siteKey: string | null): TurnstileState {
  const [container, setContainer] = useState<HTMLDivElement | null>(null);
  const widgetId = useRef<string | null>(null);

  // The state machine lives in captchaStatus.ts. It is kept in a ref as well, so an event from Turnstile always sees
  // the latest state (and the silent-reset decision is made on it) without waiting for a re-render.
  const [state, setState] = useState<CaptchaState>(INITIAL_CAPTCHA_STATE);
  const latest = useRef<CaptchaState>(INITIAL_CAPTCHA_STATE);
  const dispatch = useCallback((event: CaptchaEvent) => {
    const result = captchaReduce(latest.current, event);
    latest.current = result.state;
    setState(result.state);
    return result.effect;
  }, []);

  // The soft "taking longer than usual" notice: only counts while a widget is being drawn and has no token.
  const clockRunning = slowClockRunning(state);
  useEffect(() => {
    if (!clockRunning) return undefined;
    const timer = window.setTimeout(() => dispatch({ type: 'slowTimer' }), CAPTCHA_SLOW_MS);
    return () => window.clearTimeout(timer);
  }, [clockRunning, state.attempt, dispatch]);

  // Draw the widget when there is a container (and again after a retry). Cleanup removes it.
  useEffect(() => {
    if (!siteKey || !container) return undefined;
    let active = true;
    let id: string | null = null;
    dispatch({ type: 'renderStarted' });
    loadTurnstileScript().then(
      () => {
        if (!active || !window.turnstile) return;
        const onError = (code?: unknown) => {
          // the code only (a short number), never a token or a key
          console.warn('[turnstile] error code', safeErrorCode(code));
          if (dispatch({ type: 'error' }) === 'reset-widget' && id && window.turnstile) window.turnstile.reset(id);
        };
        id = window.turnstile.render(container, {
          sitekey: siteKey,
          callback: (value) => dispatch({ type: 'token', value }),
          'expired-callback': () => dispatch({ type: 'expired' }),
          'error-callback': onError,
          'timeout-callback': () => {
            console.warn('[turnstile] timeout');
            if (dispatch({ type: 'timeout' }) === 'reset-widget' && id && window.turnstile) window.turnstile.reset(id);
          },
          // a token that expires, or a challenge that times out, is replaced by Turnstile itself
          'refresh-expired': 'auto',
          'refresh-timeout': 'auto',
        });
        widgetId.current = id;
      },
      () => {
        if (active) dispatch({ type: 'scriptFailed' });
      },
    );
    return () => {
      active = false;
      if (id && window.turnstile) window.turnstile.remove(id);
      widgetId.current = null;
      dispatch({ type: 'containerGone' });
    };
  }, [siteKey, container, state.attempt, dispatch]);

  // Tokens are single use: call after every attempt.
  const reset = useCallback(() => {
    dispatch({ type: 'tokenUsed' });
    if (widgetId.current && window.turnstile) window.turnstile.reset(widgetId.current);
  }, [dispatch]);

  const retry = useCallback(() => {
    dispatch({ type: 'retry' });
  }, [dispatch]);

  return {
    enabled: siteKey !== null,
    token: state.token,
    failed: state.failed,
    slow: state.slow,
    retry,
    reset,
    containerRef: setContainer,
  };
}
