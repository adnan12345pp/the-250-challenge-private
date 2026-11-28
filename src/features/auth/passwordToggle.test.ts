import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import { passwordToggleView } from './passwordToggle';
import changePage from './ChangePasswordPage.tsx?raw';
import forgotPage from './ForgotPasswordPage.tsx?raw';
import loginPage from './LoginPage.tsx?raw';
import passwordField from './PasswordField.tsx?raw';
import signupPage from './SignupPage.tsx?raw';
import textField from './TextField.tsx?raw';

describe('passwordToggleView', () => {
  it('starts hidden: password input, button not pressed, offers "Show password"', () => {
    expect(passwordToggleView(false)).toEqual({ inputType: 'password', pressed: false, label: 'showPassword' });
  });

  it('when shown: text input, button pressed, offers "Hide password"', () => {
    expect(passwordToggleView(true)).toEqual({ inputType: 'text', pressed: true, label: 'hidePassword' });
  });

  it('has the agreed button names in copy', () => {
    expect(copy.auth.common.showPassword).toBe('Show password');
    expect(copy.auth.common.hidePassword).toBe('Hide password');
  });
});

// There is no DOM test setup in this project, so the wiring is guarded by reading the source.
describe('every password input has the toggle and keeps its autocomplete', () => {
  const pages: Array<[string, string, number, string]> = [
    ['LoginPage', loginPage, 1, 'current-password'],
    ['SignupPage', signupPage, 2, 'new-password'],
    ['ChangePasswordPage (also the forced change after an admin reset)', changePage, 2, 'new-password'],
    ['ForgotPasswordPage (OTP flag path)', forgotPage, 2, 'new-password'],
  ];

  it.each(pages)('%s', (_name, source, fields, autoComplete) => {
    expect(source.match(/<PasswordField\b/g)?.length).toBe(fields);
    // no field is left as a bare password input
    expect(source).not.toContain('type="password"');
    // the autocomplete attribute stays on each password field
    expect(source.match(new RegExp(`autoComplete="${autoComplete}"`, 'g'))?.length).toBe(fields);
  });

  it('the toggle button is a non-submitting, labelled, pressed-state button', () => {
    expect(passwordField).toContain('type="button"');
    expect(passwordField).toContain('aria-label={copy.auth.common[view.label]}');
    expect(passwordField).toContain('aria-pressed={view.pressed}');
    // state lives in the component (so it resets on unmount) and drops when the tab is hidden
    expect(passwordField).toContain("document.visibilityState === 'hidden'");
    // it must not set an autocomplete or name of its own: the page's attributes pass straight through
    expect(passwordField).not.toMatch(/autoComplete=|\bname=/);
  });

  it('TextField only gets the trailing slot when asked', () => {
    expect(textField).toContain("trailing ? 'auth-field__input auth-field__input--with-trailing' : 'auth-field__input'");
  });
});
