import { createClient } from '@supabase/supabase-js';
import { getEnv } from './env';

// Single place the browser client is created. Uses the publishable key only.
const env = getEnv();

export const supabase = createClient(env.supabaseUrl, env.supabasePublishableKey);
