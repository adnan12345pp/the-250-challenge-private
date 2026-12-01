import { describe, expect, it } from 'vitest';
import payCard from './PayCard.tsx?raw';
import profileView from './ProfileView.tsx?raw';
import statusCard from './StatusCard.tsx?raw';

// No DOM test setup in this project: the wiring is guarded by reading the source.
describe('the earlier-month pending notice on the donor dashboard', () => {
  it('is one Notice in the status card (above the stats and the pay card), from the shared helper', () => {
    expect(statusCard).toContain('const earlier = earlierPendingNotice(status);');
    expect(statusCard).toContain('{earlier !== null && <Notice>{earlier}</Notice>}');
  });

  it('does not touch the pay card or whether it is shown: payment of this month stays open', () => {
    expect(payCard).not.toMatch(/earlier/i);
    expect(profileView).not.toMatch(/earlier/i);
    expect(profileView).toContain('describeState(status).showPay');
  });
});
