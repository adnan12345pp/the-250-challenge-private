import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { getEnv } from './env';

// Single place the browser client is created, lazily on first use, so that importing this module
// never throws when the environment is incomplete (main.tsx shows the configuration error instead).
// Uses the publishable key only.
let client: SupabaseClient | undefined;

export function getSupabase(): SupabaseClient {
  if (!client) {
    const env = getEnv();
    client = createClient(env.supabaseUrl, env.supabasePublishableKey);
  }
  return client;
}
