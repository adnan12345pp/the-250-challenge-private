import { Link } from 'react-router';
import logo from '../../assets/logo.webp';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { useHomePath } from '../auth/useHomePath';
import { fillSection, type InfoSection } from './fillSection';
import './info.css';

interface InfoPageProps {
  title: string;
  updated?: string;
  sections: readonly InfoSection[];
}

// A plain reading page (About, Privacy): brand header, one card, links between the pages.
export function InfoPage({ title, updated, sections }: InfoPageProps) {
  const home = useHomePath();
  return (
    <div className="info-page">
      <header className="info-header">
        <Link className="info-header__brand" to={home}>
          <img className="info-header__logo" src={logo} alt="" />
          <span className="info-header__name">{copy.brand.headerName}</span>
        </Link>
        <Link className="btn btn--secondary" to={home}>
          {copy.pages.backHome}
        </Link>
      </header>

      <main>
        <Card className="info-card">
          <h1 className="info-card__title">{title}</h1>
          {updated && <p className="info-card__updated">{updated}</p>}
          {sections.map((section) => {
            const filled = fillSection(section);
            return (
              <section key={section.heading} className="info-section">
                <h2 className="info-section__heading">{filled.heading}</h2>
                {filled.paragraphs.map((paragraph) => (
                  <p key={paragraph} className="info-section__text">
                    {paragraph}
                  </p>
                ))}
              </section>
            );
          })}
        </Card>
      </main>

      <footer className="info-footer" aria-label={copy.footer.navLabel}>
        <Link to="/about">{copy.footer.about}</Link>
        <Link to="/privacy">{copy.footer.privacy}</Link>
      </footer>
    </div>
  );
}
