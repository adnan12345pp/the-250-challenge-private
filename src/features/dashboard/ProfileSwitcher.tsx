import { useId } from 'react';
import { copy, fill } from '../../content/copy';
import type { ProfileSummary } from './status';

interface ProfileSwitcherProps {
  profiles: readonly ProfileSummary[];
  selectedId: string;
  onSelect: (id: string) => void;
}

// One login, several donor profiles (family members). Shown only when there are two or more.
export function ProfileSwitcher({ profiles, selectedId, onSelect }: ProfileSwitcherProps) {
  const name = useId();
  return (
    <fieldset className="switcher">
      <legend className="switcher__legend">{copy.dashboard.switcherTitle}</legend>
      <div className="switcher__list">
        {profiles.map((profile) => (
          <label key={profile.id} className="switcher__option">
            <input
              className="switcher__input visually-hidden"
              type="radio"
              name={name}
              value={profile.id}
              checked={profile.id === selectedId}
              onChange={() => onSelect(profile.id)}
            />
            <span className="switcher__card">
              <span className="switcher__name">{profile.full_name}</span>
              {profile.care_of && (
                <span className="switcher__sub">{fill(copy.dashboard.careOf, { name: profile.care_of })}</span>
              )}
              {!profile.is_active && (
                <span className="status-chip status-chip--deactivated">{copy.dashboard.switcherDeactivated}</span>
              )}
            </span>
          </label>
        ))}
      </div>
    </fieldset>
  );
}
