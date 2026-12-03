import { Link } from 'react-router';
import { copy } from '../../content/copy';
import { FEEDBACK_FORM_URL } from '../../content/links';
import './guest.css';

// The shared footer: the Trust name, About, Privacy and an outside feedback form. The feedback link opens in a new tab
// and carries nothing about the visitor (no query string). Put it last in a ".page-shell" so it sits at the bottom of
// a short page and after the content of a long one.
export function GuestFooter() {
  return (
    <footer className="guest-footer">
      <p className="guest-footer__name">{copy.footer.name}</p>
      <nav className="guest-footer__links" aria-label={copy.footer.navLabelWithFeedback}>
        <Link to="/about">{copy.footer.about}</Link>
        <Link to="/privacy">{copy.footer.privacy}</Link>
        <a href={FEEDBACK_FORM_URL} target="_blank" rel="noopener noreferrer" aria-label={copy.footer.feedbackAria}>
          {copy.footer.feedback}
        </a>
      </nav>
    </footer>
  );
}
