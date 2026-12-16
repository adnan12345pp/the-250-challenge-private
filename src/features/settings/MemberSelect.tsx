import { useId } from 'react';
import { copy } from '../../content/copy';
import type { ProfileSummary } from '../dashboard/status';
import { memberOptionLabel } from './profiles';
import './settings.css';

interface MemberSelectProps {
  profiles: readonly ProfileSummary[];
  selectedId: string;
  onSelect: (id: string) => void;
}

// Inline member pill chooser (no OS modal/dropdown popup). Shown only when the login has more than one member.
export function MemberSelect({ profiles, selectedId, onSelect }: MemberSelectProps) {
  const labelId = useId();
  return (
    <div className="pill-chooser" role="radiogroup" aria-labelledby={labelId}>
      <span id={labelId} className="visually-hidden">
        {copy.dashboard.switcherTitle}
      </span>
      {profiles.map((profile) => {
        const selected = profile.id === selectedId;
        return (
          <button
            key={profile.id}
            type="button"
            role="radio"
            aria-checked={selected}
            className={`pill-chooser__btn${selected ? ' is-active' : ''}`}
            onClick={() => onSelect(profile.id)}
          >
            {memberOptionLabel(profile)}
          </button>
        );
      })}
    </div>
  );
}
