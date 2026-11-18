import type { ReactNode } from 'react';

interface PlaceholderProps {
  name: string;
  path: string;
  children?: ReactNode;
}

export function Placeholder({ name, path, children }: PlaceholderProps) {
  return (
    <main className="placeholder">
      <section className="placeholder__card">
        <h1 className="placeholder__title">{name}</h1>
        <p className="placeholder__path">
          Route <code>{path}</code>
        </p>
        <p className="placeholder__note">Placeholder screen</p>
        {children}
      </section>
    </main>
  );
}
