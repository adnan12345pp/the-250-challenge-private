import { copy } from '../../content/copy';

// "About" is plain text on purpose: the /about route does not exist yet.
export function GuestFooter() {
  return (
    <footer className="guest-footer">
      <p className="guest-footer__name">{copy.footer.name}</p>
      <p className="guest-footer__about">{copy.footer.about}</p>
    </footer>
  );
}
