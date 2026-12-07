import type { ReactNode } from 'react';
import { BackButton } from '../../components/ui/BackButton';
import { Card } from '../../components/ui/Card';
import { TextWithOfficePhones } from '../../components/ui/TextWithOfficePhones';
import { copy } from '../../content/copy';
import { useHomePath } from '../auth/useHomePath';
import { GuestFooter } from '../guest/GuestFooter';
import './info.css';

export interface InfoSection {
  heading: string;
  paragraphs: readonly string[];
}

interface InfoPageProps {
  title: string;
  updated?: string;
  sections: readonly InfoSection[];
  // drawn under the text card
  after?: ReactNode;
}

// A plain reading page (About, Privacy): the bar with back button and title, one card, the shared footer.
export function InfoPage({ title, updated, sections, after }: InfoPageProps) {
  const home = useHomePath();
  return (
    <div className="info-page page-shell">
      <header className="page-header">
        <BackButton to={home} label={copy.pages.backHome} />
        <h1 className="page-header__title">{title}</h1>
      </header>

      <main>
        <Card className="info-card">
          {updated && <p className="info-card__updated">{updated}</p>}
          {sections.map((section) => (
            <section key={section.heading} className="info-section">
              <h2 className="info-section__heading">{section.heading}</h2>
              {section.paragraphs.map((paragraph) => (
                <p key={paragraph} className="info-section__text">
                  <TextWithOfficePhones text={paragraph} />
                </p>
              ))}
            </section>
          ))}
        </Card>
        {after}
      </main>

      <GuestFooter />
    </div>
  );
}
