import { copy, fill } from '../../content/copy';

// Shown instead of a "forgot password" form while SMS codes are off (VITE_REQUIRE_OTP not set).
export function ContactOffice() {
  return (
    <div className="auth-contact">
      <p className="auth-contact__title">{copy.auth.contact.title}</p>
      <p className="auth-contact__text">{fill(copy.auth.contact.forgotText, { phone: copy.auth.contact.officePhone })}</p>
    </div>
  );
}
