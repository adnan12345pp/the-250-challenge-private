import { Link } from 'react-router';
import { ArrowLeftIcon } from './icons';
import './ui.css';

// The one back control: a small round outlined button (44px tap target) with an arrow and NO visible text. `label` is its accessible name
// (say where it goes, e.g. "Back to settings"). It always goes to an explicit place, never to the browser history.
export function BackButton({ to, label }: { to: string; label: string }) {
  return (
    <Link className="back-button" to={to} aria-label={label}>
      <ArrowLeftIcon size={18} />
    </Link>
  );
}
