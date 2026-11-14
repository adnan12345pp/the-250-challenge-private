/// <reference types="vite/client" />

// Only VITE_-prefixed variables are exposed to the browser. Never add a secret or service-role key here.
interface ImportMetaEnv {
  readonly VITE_SUPABASE_URL?: string;
  readonly VITE_SUPABASE_PUBLISHABLE_KEY?: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
