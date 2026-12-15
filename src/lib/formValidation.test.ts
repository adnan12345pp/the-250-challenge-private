import { describe, expect, it, vi } from 'vitest';
import changePasswordPage from '../features/auth/ChangePasswordPage.tsx?raw';
import completeRegistration from '../features/auth/CompleteRegistration.tsx?raw';
import forgotPasswordPage from '../features/auth/ForgotPasswordPage.tsx?raw';
import loginPage from '../features/auth/LoginPage.tsx?raw';
import otpStep from '../features/auth/OtpStep.tsx?raw';
import sharesSection from '../features/auth/SharesSection.tsx?raw';
import signupPage from '../features/auth/SignupPage.tsx?raw';
import payCard from '../features/dashboard/PayCard.tsx?raw';
import addMember from '../features/settings/AddMember.tsx?raw';
import editProfile from '../features/settings/EditProfile.tsx?raw';
import { focusFirstInvalid } from './formValidation';

describe('focusFirstInvalid', () => {
  it('scrolls the first invalid field into center view and focuses it without overriding scroll', () => {
    const scrollIntoView = vi.fn();
    const focus = vi.fn();
    const target = { scrollIntoView, focus } as unknown as HTMLElement;
    const querySelector = vi.fn(() => target);

    const found = focusFirstInvalid({ querySelector });

    expect(querySelector).toHaveBeenCalledWith('[aria-invalid="true"]');
    expect(found).toBe(target);
    expect(scrollIntoView).toHaveBeenCalledWith({ behavior: 'smooth', block: 'center' });
    expect(focus).toHaveBeenCalledWith({ preventScroll: true });
  });

  it('returns null when form is null or no invalid element exists', () => {
    expect(focusFirstInvalid(null)).toBeNull();
    const querySelector = vi.fn(() => null);
    expect(focusFirstInvalid({ querySelector })).toBeNull();
  });
});

describe('SharesSection and form scroll/focus wiring', () => {
  it('marks both the shares stepper and commitment checkbox with aria-invalid when invalid', () => {
    expect(sharesSection).toContain('aria-invalid={sharesError ? true : undefined}');
    expect(sharesSection).toContain('aria-invalid={acceptedError ? true : undefined}');
  });

  const singleFormPages = [
    ['SignupPage', signupPage],
    ['LoginPage', loginPage],
    ['ChangePasswordPage', changePasswordPage],
    ['CompleteRegistration', completeRegistration],
    ['AddMember', addMember],
    ['EditProfile', editProfile],
    ['PayCard', payCard],
    ['OtpStep', otpStep],
  ] as const;

  it.each(singleFormPages)('%s wires useFormValidation without an inline summary notice above submit', (_name, source) => {
    expect(source).toContain('useFormValidation()');
    expect(source).toContain('ref={validation.formRef}');
    expect(source).toContain('validation.reportInvalid()');
    expect(source).not.toContain('FormValidationNotice');
  });

  it('ForgotPasswordPage wires useFormValidation on both phone and password forms without summary notice', () => {
    expect(forgotPasswordPage).toContain('phoneValidation.reportInvalid()');
    expect(forgotPasswordPage).toContain('passwordValidation.reportInvalid()');
    expect(forgotPasswordPage).not.toContain('FormValidationNotice');
  });
});
