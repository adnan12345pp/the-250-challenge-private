import { copy } from '../../content/copy';
import { Notice } from './Notice';

/** Compact inline error notice rendered right above a form's submit button when validation fails. */
export function FormValidationNotice({ visible }: { visible: boolean }) {
  if (!visible) return null;
  return (
    <Notice tone="error" className="notice--validation">
      {copy.auth.validation.summary}
    </Notice>
  );
}
