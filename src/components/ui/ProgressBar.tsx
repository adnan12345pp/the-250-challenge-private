import { percentOf } from '../../lib/format';
import './ui.css';

interface ProgressBarProps {
  value: number;
  max: number;
  label: string;
  // 'paid' is the orange second bar (shares paid this month); the default is the green main bar
  tone?: 'primary' | 'paid';
}

export function ProgressBar({ value, max, label, tone = 'primary' }: ProgressBarProps) {
  const percent = percentOf(value, max);
  return (
    <div
      className="progress"
      role="progressbar"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={max}
      aria-valuenow={Math.min(Math.max(value, 0), max)}
      aria-valuetext={`${percent}%`}
    >
      <div className={tone === 'paid' ? 'progress__fill progress__fill--paid' : 'progress__fill'} style={{ width: `${percent}%` }} />
    </div>
  );
}
