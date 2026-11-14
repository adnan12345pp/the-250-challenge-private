// ALL user-facing text lives here. Edit the strings freely.
// Placeholders like {count} are filled with fill(). Keep the placeholder names unchanged.

export const copy = {
  brand: {
    trustName: 'Al Athariya Educational Trust',
    headerName: 'Al Athariya Trust',
    tagline: 'Community support for education',
    logoAlt: 'Al Athariya Educational Trust logo',
  },
  splash: {
    status: 'Loading',
  },
  header: {
    loginRegister: 'Log In / Register',
  },
  campaign: {
    title: 'The 250 Challenge',
    pricing: '1 share = ₹250 per month',
    body1: 'A community effort to support education through monthly shares.',
    body2: 'Take part with one share or more, at your own pace.',
  },
  stats: {
    targetLabel: 'Campaign target',
    targetValue: '{count} shares',
    remainingLabel: 'Shares remaining',
    remainingValue: '{count}',
  },
  progress: {
    title: 'Campaign progress',
    taken: 'Shares taken {taken} / {max} ({percent}%)',
    participants: 'Total participants {count}',
    aria: 'Shares taken',
  },
  guest: {
    title: 'Contribute as Guest',
    intro: 'No sign-up needed. Choose an amount and continue in your UPI app.',
    quickLabel: 'Quick amount',
    customLabel: 'Custom amount',
    customHint: 'Whole rupees, from ₹{min} to ₹{maxAmount}',
    button: 'Contribute via UPI',
    afterTap: 'Guest payments are not recorded or confirmed on this site.',
  },
  amount: {
    notWhole: 'Enter a whole number of rupees.',
    tooLow: 'The minimum amount is ₹{min}.',
    tooHigh: 'The maximum amount is ₹{maxAmount}.',
  },
  fallback: {
    title: 'UPI app did not open? Scan the QR or copy the UPI ID',
    qrAlt: 'UPI QR code',
    upiIdLabel: 'UPI ID',
    copy: 'Copy',
    copied: 'Copied',
    copyFailed: 'Could not copy. Select the UPI ID and copy it by hand.',
  },
  upi: {
    payeeName: 'Al Athariya Educational Trust',
    note: 'The 250 Challenge',
  },
  monthly: {
    title: 'Become a monthly donor',
    body: 'Commit to one or more shares each month.',
    register: 'Register',
    login: 'Already committed? Log in',
  },
  footer: {
    name: 'Al Athariya Educational Trust',
    about: 'About',
  },
  states: {
    loading: 'Loading…',
    error: 'Could not load this information.',
    upiError: 'Could not load the UPI details.',
    retry: 'Retry',
  },
} as const;

export function fill(template: string, values: Record<string, string | number>): string {
  return template.replace(/\{(\w+)\}/g, (match, key: string) => {
    const value = values[key];
    return value === undefined ? match : String(value);
  });
}
