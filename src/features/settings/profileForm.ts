// Edit profile: validation, change detection and error mapping. The bounds are the ones in
// src/features/auth/validation.ts. The SQL (update_donor_profile_details, register_donor_profile) has the same
// maximums, but still accepts a name of 2 characters.
import { copy } from '../../content/copy';
import { isNetworkError } from '../auth/errors';
import { validateCareOf, validateFullName } from '../auth/validation';

export interface ProfileFormValues {
  name: string;
  careOf: string;
}

export type ProfileFormCheck =
  | { ok: true; name: string; careOf: string | null }
  | { ok: false; nameError: string | null; careOfError: string | null };

export function validateProfileForm(values: ProfileFormValues, savedName?: string): ProfileFormCheck {
  const name = validateFullName(values.name, savedName);
  const careOf = validateCareOf(values.careOf);
  if (name.ok && careOf.ok) return { ok: true, name: name.value, careOf: careOf.value };
  return {
    ok: false,
    nameError: name.ok ? null : name.reason === 'too_short' ? copy.auth.validation.nameTooShort : copy.auth.validation.nameTooLong,
    careOfError: careOf.ok ? null : copy.auth.validation.careOfTooLong,
  };
}

// True when the trimmed values differ from the saved ones (a blank C/o equals "no C/o").
export function profileFormChanged(saved: { full_name: string; care_of: string | null }, values: ProfileFormValues): boolean {
  const careOf = values.careOf.trim() === '' ? null : values.careOf.trim();
  return values.name.trim() !== saved.full_name || careOf !== saved.care_of;
}

export type ProfileErrorKey = 'notFound' | 'duplicateMember' | 'network' | 'generic';

export function mapProfileError(error: unknown): ProfileErrorKey {
  const message =
    typeof error === 'object' && error !== null && typeof (error as { message?: unknown }).message === 'string'
      ? (error as { message: string }).message
      : '';
  if (/profile not found or unauthorized/i.test(message)) return 'notFound';
  // another profile of this login already has the same name and C/o
  if (/already on your login/i.test(message)) return 'duplicateMember';
  if (isNetworkError(error)) return 'network';
  return 'generic';
}

export function profileErrorText(key: ProfileErrorKey): string {
  return key === 'notFound' ? copy.profile.notFound : copy.profile.errors[key];
}
