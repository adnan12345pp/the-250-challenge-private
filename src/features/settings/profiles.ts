// How many donor profiles one login may have. The database enforces the same number in register_donor_profile
// (deactivated profiles count), so this only drives the screens.
import { copy, fill } from '../../content/copy';

export const MAX_PROFILES = 10;

export function canAddProfile(count: number): boolean {
  return count < MAX_PROFILES;
}

export function profileCountText(count: number): string {
  return fill(copy.settings.addRowSub, { count, max: MAX_PROFILES });
}

export function profileLimitText(): string {
  return fill(copy.settings.addRowFull, { max: MAX_PROFILES });
}
