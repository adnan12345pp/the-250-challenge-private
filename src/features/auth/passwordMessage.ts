// One place for the password texts shown by Signup, Change password and Forgot password.
import { copy } from '../../content/copy';
import type { PasswordFailure, PasswordRole } from '../../lib/password';

export function passwordErrorMessage(reason: PasswordFailure, role: PasswordRole = 'donor'): string {
  switch (reason) {
    case 'empty':
      return copy.auth.validation.passwordEmpty;
    case 'too_short':
      return role === 'admin' ? copy.auth.validation.passwordTooShortAdmin : copy.auth.validation.passwordTooShort;
    case 'too_long':
      return copy.auth.validation.passwordTooLong;
    case 'common':
      return copy.auth.validation.passwordCommon;
    case 'mismatch':
      return copy.auth.validation.passwordMismatch;
  }
}

export function passwordHint(role: PasswordRole = 'donor'): string {
  return role === 'admin' ? copy.auth.common.passwordHintAdmin : copy.auth.common.passwordHint;
}
