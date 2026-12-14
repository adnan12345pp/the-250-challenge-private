import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import icons from '../../components/ui/icons.tsx?raw';
import editProfile from '../settings/EditProfile.tsx?raw';
import loginPage from './LoginPage.tsx?raw';
import phoneVerifyNote from './PhoneVerifyNote.tsx?raw';
import signupPage from './SignupPage.tsx?raw';
import textField from './TextField.tsx?raw';

// No DOM test setup in this project: the wiring is guarded by reading the source.
describe('registration mobile number info tooltip', () => {
  it('uses the confirmed copy text', () => {
    expect(copy.auth.signup.phoneInfoText).toBe('The Trust office may verify this number.');
    expect(copy.auth.signup.phoneInfoLabel).toBe('Mobile number note');
  });

  it('defines a neutral CircleInfoIcon ("i" inside a circle)', () => {
    expect(icons).toContain('export function CircleInfoIcon');
    expect(icons).toContain('M12 16v-4M12 8h.01');
  });

  it('starts open by default, uses CircleInfoIcon, and handles toggle, outside tap, and Escape', () => {
    expect(phoneVerifyNote).toContain('useState(true)');
    expect(phoneVerifyNote).toContain('<CircleInfoIcon');
    expect(phoneVerifyNote).toContain('type="button"');
    expect(phoneVerifyNote).toContain('aria-expanded={open}');
    expect(phoneVerifyNote).toContain('aria-controls={bubbleId}');
    expect(phoneVerifyNote).toContain('aria-hidden={!open}');
    expect(phoneVerifyNote).toContain('auth-field__info-popover--open');
    expect(phoneVerifyNote).toContain('pointerdown');
    expect(phoneVerifyNote).toContain("event.key === 'Escape'");
  });

  it('wires hintAction only on the registration mobile number field', () => {
    expect(textField).toContain('hintAction?: ReactNode;');
    expect(signupPage).toContain('hintAction={<PhoneVerifyNote />}');
    expect(loginPage).not.toContain('PhoneVerifyNote');
    expect(loginPage).not.toContain('hintAction=');
    expect(editProfile).not.toContain('PhoneVerifyNote');
    expect(editProfile).not.toContain('hintAction=');
  });
});
