import { Link } from 'react-router';
import { copy } from '../../content/copy';

// The footer links to the two reading pages: About and Privacy.
export function GuestFooter() {
  return (
    <footer className="guest-footer">
      <p className="guest-footer__name">{copy.footer.name}</p>
      <nav className="guest-footer__links" aria-label={copy.footer.navLabel}>
        <Link to="/about">{copy.footer.about}</Link>
        <Link to="/privacy">{copy.footer.privacy}</Link>
      </nav>
    </footer>
  );
}
