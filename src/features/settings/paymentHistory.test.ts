import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';
import router from '../../app/router.tsx?raw';
import api from './historyApi.ts?raw';
import page from './PaymentHistoryPage.tsx?raw';
import links from './ProfileLinks.tsx?raw';
import settings from './Settings.tsx?raw';
import {
  HISTORY_PAGE_SIZE,
  appendPage,
  entryDetail,
  entryMember,
  monthChoices,
  parseMemberChoice,
  parseMonthChoice,
  parsePaymentHistory,
  sharedNames,
} from './paymentHistory';

const entry = {
  claim_id: 'c1',
  profile_id: 'p1',
  full_name: 'Amina Khan',
  care_of: 'Hameed',
  cycle_id: '2026-11',
  amount: 250,
  status: 'VERIFIED',
  verified_at: '2026-12-05T10:00:00+05:30',
  reason: null,
};
const answer = { total: 1, months: ['2026-11'], items: [entry] };

describe('parsePaymentHistory', () => {
  it('reads the answer', () => {
    expect(parsePaymentHistory(answer)).toEqual(answer);
  });

  it('is tolerant of the optional parts and of extra keys, which it never keeps', () => {
    const { care_of: _a, verified_at: _b, reason: _c, ...bare } = entry;
    const parsed = parsePaymentHistory({ total: '1', items: [{ ...bare, amount: '250.00', reference_no: '123456789012' }], extra: true });
    expect(parsed).toEqual({ total: 1, months: [], items: [{ ...bare, care_of: null, verified_at: null, reason: null }] });
    expect(parsePaymentHistory({ ...answer, months: ['2026-11', 'x', 5] }).months).toEqual(['2026-11']);
  });

  it('refuses what would show a wrong payment (error with Retry instead)', () => {
    for (const bad of [null, [], {}, { total: 0 }, { ...answer, total: 'many' }]) expect(() => parsePaymentHistory(bad)).toThrow();
    for (const patch of [{ status: 'PAID' }, { amount: null }, { cycle_id: 'November' }, { claim_id: 5 }]) {
      expect(() => parsePaymentHistory({ ...answer, items: [{ ...entry, ...patch }] })).toThrow();
    }
  });
});

describe('what an entry says', () => {
  it('has the four statuses, with a waiting one in kind words', () => {
    expect(copy.paymentHistory.status).toEqual({ PENDING: 'Waiting for review', VERIFIED: 'Verified', REJECTED: 'Rejected', REVERSED: 'Reversed' });
  });

  it('gives the verified date, or the reason of a rejection or a reversal, and nothing else', () => {
    expect(entryDetail({ status: 'VERIFIED', verified_at: '2026-12-05T10:00:00+05:30', reason: null })).toBe('Verified on 5 Dec 2026');
    expect(entryDetail({ status: 'VERIFIED', verified_at: null, reason: null })).toBeNull();
    expect(entryDetail({ status: 'PENDING', verified_at: null, reason: 'x' })).toBeNull();
    expect(entryDetail({ status: 'REJECTED', verified_at: null, reason: 'Amount does not match' })).toBe('Reason: Amount does not match');
    expect(entryDetail({ status: 'REVERSED', verified_at: null, reason: 'Entered twice' })).toBe('Reason: Entered twice');
    expect(entryDetail({ status: 'REJECTED', verified_at: null, reason: null })).toBeNull();
  });

  it('adds the care of only for members who share a name', () => {
    const shared = sharedNames([{ full_name: 'Amina Khan' }, { full_name: ' amina  khan' }, { full_name: 'Zaid' }]);
    expect(entryMember(entry, shared)).toBe('Amina Khan · C/o Hameed');
    expect(entryMember({ full_name: 'Zaid', care_of: 'Amina' }, shared)).toBe('Zaid');
    expect(entryMember({ full_name: 'Amina Khan', care_of: null }, shared)).toBe('Amina Khan');
    expect(entryMember(entry, sharedNames([{ full_name: 'Amina Khan' }]))).toBe('Amina Khan');
  });
});

describe('the choosers and paging', () => {
  it('reads the address tolerantly', () => {
    expect(parseMonthChoice('2026-11')).toBe('2026-11');
    for (const value of [null, '', 'all', '2026-13']) expect(parseMonthChoice(value)).toBeNull();
    expect(parseMemberChoice('p1', [{ id: 'p1' }])).toBe('p1');
    expect(parseMemberChoice('someone-else', [{ id: 'p1' }])).toBeNull();
    expect(parseMemberChoice(null, [{ id: 'p1' }])).toBeNull();
  });

  it('offers the months with entries, keeping the one being looked at', () => {
    expect(monthChoices(['2026-12', '2026-10'], null)).toEqual(['2026-12', '2026-10']);
    expect(monthChoices(['2026-12', '2026-10'], '2026-11')).toEqual(['2026-12', '2026-11', '2026-10']);
  });

  it('asks 50 at a time and never shows an entry twice', () => {
    expect(HISTORY_PAGE_SIZE).toBe(50);
    const first = parsePaymentHistory({ total: 3, months: ['2026-11'], items: [entry, { ...entry, claim_id: 'c2' }] });
    const next = parsePaymentHistory({ total: 3, months: ['2026-11'], items: [{ ...entry, claim_id: 'c2' }, { ...entry, claim_id: 'c3' }] });
    expect(appendPage(first, next).items.map((item) => item.claim_id)).toEqual(['c1', 'c2', 'c3']);
    expect(api).toContain('p_limit: HISTORY_PAGE_SIZE');
    expect(api).toContain("rpc('get_my_payment_history'");
  });
});

// No DOM test setup in this project: the wiring is guarded by reading the source.
describe('the Payment history screen is wired', () => {
  it('has a protected route and is the first row of the MORE group', () => {
    expect(router).toMatch(/path: '\/settings\/history',[\s\S]{0,80}<RequireAuth>[\s\S]{0,60}<PaymentHistoryPage \/>/);
    expect(links).toContain('to="/settings/history"');
    expect(settings.indexOf('<PaymentHistoryRow />')).toBeGreaterThan(settings.indexOf('copy.settings.sectionMore'));
    expect(settings.indexOf('<PaymentHistoryRow />')).toBeLessThan(settings.indexOf('<AddMemberRow'));
    expect(copy.paymentHistory.title).toBe('Payment history');
    expect(copy.paymentHistory.rowSub).toBe('All members, every month');
  });

  it('has loading, error with Retry, two kinds of empty, and Show more', () => {
    for (const marker of ['<SkeletonRows />', '<ErrorState', 'onRetry={retry}', 'text.emptyChoice : text.empty', 'history.loadMore', 'text.moreError']) {
      expect(page).toContain(marker);
    }
  });

  it('shows no transaction ID or reference and offers nothing to download', () => {
    expect(page).not.toMatch(/reference_no|payment_ref|utr|download|\bnotes\b/i);
    expect(JSON.stringify(copy.paymentHistory)).not.toMatch(/transaction|UTR|reference|download/i);
  });

  it('says on the privacy page that donors see their own history in Settings', () => {
    const text = copy.pages.privacy.sections.flatMap((section) => section.paragraphs).join('\n');
    expect(text).toContain('in Settings, your own payment history');
    expect(copy.pages.privacy.updated).toBe('Last updated: 2 December 2026');
  });
});
