import { useEffect, useRef, useState } from 'react';

/**
 * Finds the first invalid control (`[aria-invalid="true"]`) inside a form, smoothly scrolls it to the
 * center of the viewport so its label and error remain visible, and focuses it without overriding the scroll.
 */
export function focusFirstInvalid(form: Pick<ParentNode, 'querySelector'> | null): HTMLElement | null {
  if (!form) return null;
  const target = form.querySelector<HTMLElement>('[aria-invalid="true"]');
  if (!target) return null;
  target.scrollIntoView({ behavior: 'smooth', block: 'center' });
  target.focus({ preventScroll: true });
  return target;
}

/**
 * Coordinates the inline validation summary above a form's submit button and scrolls/focuses the first
 * invalid field after React commits validation errors to the DOM.
 */
export function useFormValidation(hasErrors: boolean) {
  const formRef = useRef<HTMLFormElement>(null);
  const [showSummary, setShowSummary] = useState(false);
  const [failCount, setFailCount] = useState(0);

  useEffect(() => {
    if (!showSummary || failCount === 0) return;
    focusFirstInvalid(formRef.current);
  }, [failCount, showSummary]);

  function reportInvalid() {
    setShowSummary(true);
    setFailCount((count) => count + 1);
  }

  function resetValidationSummary() {
    setShowSummary(false);
  }

  return {
    formRef,
    showSummary: showSummary && hasErrors,
    reportInvalid,
    resetValidationSummary,
  };
}
