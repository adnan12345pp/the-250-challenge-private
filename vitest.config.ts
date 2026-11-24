import { defineConfig } from 'vitest/config';

// Unit tests for pure functions only (no DOM, no PWA plugin).
export default defineConfig({
  test: {
    environment: 'node',
    include: ['src/**/*.test.ts', 'supabase/functions/**/*.test.ts', 'scripts/**/*.test.mjs'],
  },
});
