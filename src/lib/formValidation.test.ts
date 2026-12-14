import { describe, expect, it, vi } from 'vitest';
import formValidationNoticeSource from '../components/ui/FormValidationNotice.tsx?raw';
import noticeSource from '../components/ui/Notice.tsx?raw';
import { copy } from '../content/copy';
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

describe('form validation summary notice & SharesSection aria-invalid', () => {
  it('uses an error Notice (role="alert") with the summary message', () => {
    expect(copy.auth.validation.summary).toBe('Please fix the highlighted field(s) above.');
    expect(formValidationNoticeSource).toContain('<Notice tone="error" className="notice--validation">');
    expect(noticeSource).toContain("role={tone === 'error' ? 'alert' : 'status'}");
  });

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

  it.each(singleFormPages)('%s wires useFormValidation and places FormValidationNotice above submit', (_name, source) => {
    expect(source).toContain('useFormValidation(');
    expect(source).toContain('ref={validation.formRef}');
    expect(source).toContain('validation.reportInvalid()');
    expect(source).toContain('validation.resetValidationSummary()');
    const summaryIdx = source.indexOf('<FormValidationNotice visible={validation.showSummary} />');
    const submitIdx = source.indexOf('type="submit"');
    expect(summaryIdx).toBeGreaterThan(-1);
    expect(submitIdx).toBeGreaterThan(summaryIdx);
  });

  it('ForgotPasswordPage wires useFormValidation on both phone and password forms', () => {
    expect(forgotPasswordPage).toContain('phoneValidation.reportInvalid()');
    expect(forgotPasswordPage).toContain('passwordValidation.reportInvalid()');
    expect(forgotPasswordPage).toContain('<FormValidationNotice visible={phoneValidation.showSummary} />');
    expect(forgotPasswordPage).toContain('<FormValidationNotice visible={passwordValidation.showSummary} />');
  });
});
