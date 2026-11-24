// UPI deep link: upi://pay?pa=...&pn=...&am=...&cu=INR&tn=...

export interface UpiLinkInput {
  upiId: string;
  payeeName: string;
  amount: number; // rupees
  note?: string;
}

// UPI note (tn). Registered users get their payment reference FIRST ("K7M4XQ The 250 Challenge"); guests get the
// generic note. The account statement cuts the note at about 16 characters ("The 250 Challeng"), so a reference at
// the end would be lost. The reference is a hint for the Trust office, never proof of payment.
export function composeUpiNote(baseNote: string, reference?: string | null): string {
  const ref = reference?.trim();
  return ref ? `${ref} ${baseNote}` : baseNote;
}

// Used only as the QR payload. A tapped upi:// link is rejected by GPay, Supermoney and BHIM
// ("Payment to this UPI ID or QR is not permitted"), while the same payload scanned as a QR works,
// so the link is never offered as a button.
export function buildUpiLink({ upiId, payeeName, amount, note }: UpiLinkInput): string {
  const params = new URLSearchParams();
  params.set('pa', upiId);
  params.set('pn', payeeName);
  params.set('am', amount.toFixed(2));
  params.set('cu', 'INR');
  const trimmedNote = note?.trim();
  if (trimmedNote) params.set('tn', trimmedNote);

  // URLSearchParams writes a space as "+", which many UPI apps show literally.
  // A literal "+" in a value is already "%2B", so this only changes spaces.
  return `upi://pay?${params.toString().replace(/\+/g, '%20')}`;
}
