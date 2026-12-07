import { TextWithOfficePhones } from '../../components/ui/TextWithOfficePhones';
import { copy } from '../../content/copy';

// Shown instead of a "forgot password" form while SMS codes are off (VITE_REQUIRE_OTP not set).
export function ContactOffice() {
  return (
    <div className="auth-contact">
      <p className="auth-contact__title">{copy.auth.contact.title}</p>
      <p className="auth-contact__text">
        <TextWithOfficePhones text={copy.auth.contact.forgotText} />
      </p>
    </div>
  );
}
