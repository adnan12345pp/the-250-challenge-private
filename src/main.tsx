import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { RouterProvider } from 'react-router/dom';
import '@fontsource/outfit/400.css';
import '@fontsource/outfit/500.css';
import '@fontsource/outfit/600.css';
import '@fontsource/outfit/700.css';
import './styles/tokens.css';
import './styles/global.css';
import { AppProviders } from './app/providers';
import { router } from './app/router';
import { RootErrorBoundary } from './features/info/RootErrorBoundary';
import { listenForInstall } from './features/install/installStore';
import { getEnv } from './lib/env';

function ConfigError({ message }: { message: string }) {
  return (
    <main className="config-error" role="alert">
      <h1>Configuration error</h1>
      <p>{message}</p>
    </main>
  );
}

// before anything is drawn: the browser may offer installing at once
listenForInstall();

// Fail fast with a readable message instead of a blank page when the environment is incomplete.
let configError: string | null = null;
try {
  getEnv();
} catch (err) {
  configError = err instanceof Error ? err.message : String(err);
}

const rootElement = document.getElementById('root');
if (!rootElement) throw new Error('Root element #root not found');

createRoot(rootElement).render(
  <StrictMode>
    {configError ? (
      <ConfigError message={configError} />
    ) : (
      <RootErrorBoundary>
        <AppProviders>
          <RouterProvider router={router} />
        </AppProviders>
      </RootErrorBoundary>
    )}
  </StrictMode>,
);
