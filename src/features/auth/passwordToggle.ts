// What the show/hide password button and its input should look like. Pure, so it is unit tested.

export type PasswordToggleLabel = 'showPassword' | 'hidePassword';

export interface PasswordToggleView {
  // the input type while the password is hidden / shown
  inputType: 'password' | 'text';
  // aria-pressed of the button: true while the password is visible
  pressed: boolean;
  // which copy.auth.common key names the action the button will do next
  label: PasswordToggleLabel;
}

export function passwordToggleView(visible: boolean): PasswordToggleView {
  return visible
    ? { inputType: 'text', pressed: true, label: 'hidePassword' }
    : { inputType: 'password', pressed: false, label: 'showPassword' };
}
