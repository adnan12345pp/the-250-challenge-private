// Browser-side environment. Only VITE_ variables are read.
// A secret / service-role key must never be used in frontend code.
import { parseFlag } from './flags';

export interface Env {
  supabaseUrl: string;
  supabasePublishableKey: string;
  // VITE_REQUIRE_OTP (default off): keeps the SMS OTP signup / reset path switched on.
  requireOtp: boolean;
  // VITE_TURNSTILE_SITE_KEY (public site key). null = no CAPTCHA widget.
  turnstileSiteKey: string | null;
}

export class EnvError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'EnvError';
  }
}

// sb_secret_... keys and JWTs whose payload role is "service_role" are server-only.
function isSecretKey(key: string): boolean {
  if (key.startsWith('sb_secret_')) return true;
  const parts = key.split('.');
  if (parts.length !== 3) return false;
  try {
    const b64 = (parts[1] ?? '').replace(/-/g, '+').replace(/_/g, '/');
    const padded = b64.padEnd(Math.ceil(b64.length / 4) * 4, '=');
    const payload = JSON.parse(atob(padded)) as { role?: unknown };
    return payload.role === 'service_role';
  } catch {
    return false;
  }
}

let cached: Env | undefined;

export function getEnv(): Env {
  if (cached) return cached;

  const url = import.meta.env.VITE_SUPABASE_URL?.trim() ?? '';
  const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY?.trim() ?? '';

  const missing: string[] = [];
  if (!url) missing.push('VITE_SUPABASE_URL');
  if (!key) missing.push('VITE_SUPABASE_PUBLISHABLE_KEY');
  if (missing.length > 0) {
    throw new EnvError(
      `Missing environment variable(s): ${missing.join(', ')}. ` +
        'Copy .env.example to .env.local and set them, then restart the dev server.',
    );
  }

  try {
    new URL(url);
  } catch {
    throw new EnvError('VITE_SUPABASE_URL is not a valid URL.');
  }

  if (isSecretKey(key)) {
    throw new EnvError(
      'VITE_SUPABASE_PUBLISHABLE_KEY holds a secret or service-role key. ' +
        'Use the publishable key; a secret key must never be used in frontend code.',
    );
  }

  cached = {
    supabaseUrl: url,
    supabasePublishableKey: key,
    requireOtp: parseFlag(import.meta.env.VITE_REQUIRE_OTP),
    turnstileSiteKey: import.meta.env.VITE_TURNSTILE_SITE_KEY?.trim() || null,
  };
  return cached;
}
