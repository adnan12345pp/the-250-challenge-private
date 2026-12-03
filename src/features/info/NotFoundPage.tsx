import { Link } from 'react-router';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { useHomePath } from '../auth/useHomePath';
import { GuestFooter } from '../guest/GuestFooter';
import './info.css';

// Any URL the app does not know (the catch-all route).
export function NotFoundPage() {
  const home = useHomePath();
  return (
    <div className="info-page info-page--single page-shell">
      <main>
        <Card className="info-card">
          <h1 className="info-card__title">{copy.pages.notFound.title}</h1>
          <p className="info-section__text">{copy.pages.notFound.body}</p>
          <Link className="btn btn--primary btn--block" to={home}>
            {copy.pages.notFound.home}
          </Link>
        </Card>
      </main>
      <GuestFooter />
    </div>
  );
}
