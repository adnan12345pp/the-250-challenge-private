import { copy } from '../../content/copy';
import './ui.css';

interface ErrorStateProps {
  message: string;
  onRetry: () => void;
}

export function ErrorState({ message, onRetry }: ErrorStateProps) {
  return (
    <div className="error-state" role="alert">
      <p className="error-state__message">{message}</p>
      <button type="button" className="btn btn--secondary" onClick={onRetry}>
        {copy.states.retry}
      </button>
    </div>
  );
}
