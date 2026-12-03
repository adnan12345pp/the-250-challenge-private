import { describe, expect, it } from 'vitest';
import { SIGNUP_PATH } from '../../app/paths';
import router from '../../app/router.tsx?raw';
import { copy } from '../../content/copy';
import { parseAmount } from '../../lib/amount';
import card from './ContributeCard.tsx?raw';
import component from './MonthlyNudge.tsx?raw';
import { shouldShowMonthlyNudge } from './nudgeRule';

// the amount the card passes on: the parsed rupees, or null while the field is empty or not valid
const typed = (text: string) => {
  const parsed = parseAmount(text);
  return parsed.ok ? parsed.rupees : null;
};

describe('shouldShowMonthlyNudge', () => {
  it('shows from one share (250) upwards', () => {
    expect(shouldShowMonthlyNudge(249, false)).toBe(false);
    expect(shouldShowMonthlyNudge(250, false)).toBe(true);
    expect(shouldShowMonthlyNudge(251, false)).toBe(true);
    expect(shouldShowMonthlyNudge(100000, false)).toBe(true);
    for (const amount of [0, 1, 10, 50, -250]) expect(shouldShowMonthlyNudge(amount, false)).toBe(false);
  });

  it('stays hidden with no amount or a value that is not a number', () => {
    for (const amount of [null, Number.NaN, Number.POSITIVE_INFINITY]) expect(shouldShowMonthlyNudge(amount, false)).toBe(false);
    for (const text of ['', '   ', 'abc', '250.5', '-300', '100001']) expect(shouldShowMonthlyNudge(typed(text), false), text).toBe(false);
    expect(shouldShowMonthlyNudge(typed(' 250 '), false)).toBe(true);
  });

  it('goes away below 250 and comes back at 250, unless it was dismissed', () => {
    const edits = ['300', '30', '', '250'];
    expect(edits.map((text) => shouldShowMonthlyNudge(typed(text), false))).toEqual([true, false, false, true]);
    expect(edits.map((text) => shouldShowMonthlyNudge(typed(text), true))).toEqual([false, false, false, false]);
    expect(shouldShowMonthlyNudge(100000, true)).toBe(false);
  });
});

describe('the banner on the guest page', () => {
  it('says what was agreed, with the dismiss label from copy and the link to the signup route', () => {
    expect(copy.guest.nudge).toEqual({
      text: 'Paying ₹250 or more? You can also join as a monthly donor: 1 share is ₹250 a month.',
      link: 'Register as a monthly donor',
      dismiss: 'Dismiss',
    });
    expect(component).toContain('aria-label={copy.guest.nudge.dismiss}');
    expect(component).toContain('to={SIGNUP_PATH}');
    expect(SIGNUP_PATH).toBe('/signup');
    expect(router).toContain('path: SIGNUP_PATH,');
  });

  it('sits between the amount input and the payment panel, announced politely, and never takes focus', () => {
    const input = card.indexOf('className="amount-field__input"');
    const nudge = card.indexOf('<MonthlyNudge');
    expect(input).toBeGreaterThan(-1);
    expect(nudge).toBeGreaterThan(input);
    expect(card.indexOf('<PaymentSection')).toBeGreaterThan(nudge);
    expect(component).toContain('aria-live="polite"');
    expect(component).not.toMatch(/autoFocus|\.focus\(/);
    // the payment panel gets the amount whatever the banner does
    expect(card).toContain('<PaymentSection upi={upi} onRetry={onRetryUpi} amount={amount} />');
  });

  it('remembers a dismissal in memory only', () => {
    expect(card).toContain('const [nudgeDismissed, setNudgeDismissed] = useState(false);');
    for (const source of [card, component]) expect(source).not.toMatch(/localStorage|sessionStorage|document\.cookie/);
  });
});
