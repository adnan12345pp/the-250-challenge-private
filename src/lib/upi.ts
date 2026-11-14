// UPI deep link: upi://pay?pa=...&pn=...&am=...&cu=INR&tn=...

export interface UpiLinkInput {
  upiId: string;
  payeeName: string;
  amount: number; // rupees
  note?: string;
}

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
