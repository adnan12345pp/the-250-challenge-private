import { useId } from 'react';
import { ChevronDownIcon } from '../../components/ui/icons';
import { copy } from '../../content/copy';
import type { ProfileSummary } from '../dashboard/status';
import { memberOptionLabel } from './profiles';
import './settings.css';

interface MemberSelectProps {
  profiles: readonly ProfileSummary[];
  selectedId: string;
  onSelect: (id: string) => void;
}

// One compact row that picks the member (a native select, so it works well on phones). Settings only: the
// dashboard keeps its own chooser. Shown only when the login has more than one member.
export function MemberSelect({ profiles, selectedId, onSelect }: MemberSelectProps) {
  const id = useId();
  return (
    <div className="settings-select">
      <label htmlFor={id} className="visually-hidden">
        {copy.dashboard.switcherTitle}
      </label>
      <select id={id} className="settings-select__input" value={selectedId} onChange={(event) => onSelect(event.target.value)}>
        {profiles.map((profile) => (
          <option key={profile.id} value={profile.id}>
            {memberOptionLabel(profile)}
          </option>
        ))}
      </select>
      <span className="settings-select__chevron">
        <ChevronDownIcon />
      </span>
    </div>
  );
}
