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
 * Coordinates scrolling and focusing the first invalid field after React commits validation errors to the DOM.
 */
export function useFormValidation() {
  const formRef = useRef<HTMLFormElement>(null);
  const [failCount, setFailCount] = useState(0);

  useEffect(() => {
    if (failCount === 0) return;
    focusFirstInvalid(formRef.current);
  }, [failCount]);

  function reportInvalid() {
    setFailCount((count) => count + 1);
  }

  return { formRef, reportInvalid };
}
