import { useId } from 'react';
import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { REASON_MAX } from './queue';
import './admin.css';

interface ReasonFieldProps {
  value: string;
  onChange: (value: string) => void;
  error: string | null;
  hint: string;
  presets?: readonly string[];
  disabled?: boolean;
}

// A required reason (5 to 1000 characters) for reject and reversal. Presets fill the field, they never send anything.
export function ReasonField({ value, onChange, error, hint, presets, disabled }: ReasonFieldProps) {
  const id = useId();
  return (
    <div className="admin-search">
      <label className="admin-search__label" htmlFor={id}>
        {copy.admin.payments.reasonLabel}
      </label>
      {presets && (
        <div className="reason-presets">
          {presets.map((preset) => (
            <button key={preset} type="button" className="filter-chip" disabled={disabled} onClick={() => onChange(preset)}>
              {preset}
            </button>
          ))}
        </div>
      )}
      <textarea
        id={id}
        className="admin-textarea"
        value={value}
        disabled={disabled}
        maxLength={REASON_MAX + 200}
        aria-invalid={error !== null}
        aria-describedby={`${id}-note`}
        onChange={(event) => onChange(event.target.value)}
      />
      <p className="pay-row__field-note" id={`${id}-note`}>
        <span>{hint}</span>
        <span>{fill(copy.admin.payments.reasonHintCount, { count: formatNumber(value.trim().length), max: formatNumber(REASON_MAX) })}</span>
      </p>
      {error && (
        <p className="pay-row__error" role="alert">
          {error}
        </p>
      )}
    </div>
  );
}
