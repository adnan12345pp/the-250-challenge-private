// How many donor profiles one login may have. The database enforces the same number in register_donor_profile
// (deactivated profiles count), so this only drives the screens.
import { copy, fill } from '../../content/copy';
import { MAX_CARE_OF_LENGTH } from '../auth/validation';

export const MAX_PROFILES = 10;

// "Care of" suggested when another family member is added: the full name of the primary account holder, which is
// the OLDEST profile of the login. listMyProfiles returns this login's own profiles ordered by created_at ascending,
// so the first element is the holder (there is no stored "primary" flag, and no extra query or grant is needed). Only
// the name is used, not that profile's own "care of". A deactivated first profile is still the holder. No profiles
// yet gives ''. Cut to the same 100-character limit as the field (counted as characters, like the validator).
export function defaultCareOf(profiles: ReadonlyArray<{ full_name: string }>): string {
  const first = profiles[0]?.full_name;
  if (!first) return '';
  return [...first.trim()].slice(0, MAX_CARE_OF_LENGTH).join('');
}

export function canAddProfile(count: number): boolean {
  return count < MAX_PROFILES;
}

export function profileCountText(count: number): string {
  return fill(copy.settings.addRowSub, { count, max: MAX_PROFILES });
}

export function profileLimitText(): string {
  return fill(copy.settings.addRowFull, { max: MAX_PROFILES });
}

// The text of one option in the member selector on Settings: "Name · C/o X". A deactivated member gets
// "(Deactivated)" right after the name, so a long "care of" part is what a narrow row cuts off, never the marker.
// Plain text (a native select cannot show a chip).
export function memberOptionLabel(profile: { full_name: string; care_of: string | null; is_active: boolean }): string {
  const name = profile.is_active ? profile.full_name : `${profile.full_name} ${copy.settings.optionDeactivated}`;
  return profile.care_of ? `${name} · ${fill(copy.dashboard.careOf, { name: profile.care_of })}` : name;
}
