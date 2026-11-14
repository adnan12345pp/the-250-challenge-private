import type { ReactNode } from 'react';

// App-wide providers. Empty for now; auth / data providers go here later.
export function AppProviders({ children }: { children: ReactNode }) {
  return <>{children}</>;
}
