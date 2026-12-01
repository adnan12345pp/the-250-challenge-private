import { useId, type ReactNode } from 'react';
import { Card } from '../../components/ui/Card';
import './settings.css';

// One section of the Settings list: a small capital label and its content (24 px between sections, 8 px from the
// label to the card; both set in settings.css).
export function SettingsSection({ label, children }: { label: string; children: ReactNode }) {
  const id = useId();
  return (
    <section className="settings-section" aria-labelledby={id}>
      <h2 id={id} className="settings-label">
        {label}
      </h2>
      {children}
    </section>
  );
}

// A grouped card: rows (and one block) separated by dividers inside ONE card.
export function SettingsGroup({ children, id }: { children: ReactNode; id?: string }) {
  return (
    <Card id={id} className="settings-group">
      {children}
    </Card>
  );
}
