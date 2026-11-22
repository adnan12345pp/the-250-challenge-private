import { describe, expect, it } from 'vitest';
import { parseBulkResult, mapAdminError } from './errors';
import { cronLine, cycleState, parseOverview, startedBy, type Overview } from './overview';

function payload(): Record<string, unknown> {
  return {
    cycle: {
      id: '2026-11',
      exists: true,
      initialization_status: 'INITIALIZED',
      is_active: true,
      due_date: '2026-11-10',
      claims_open: true,
      is_current: true,
      initialized_at: '2026-11-01T18:31:00+00:00',
      initialized_by: 'ensure_current_cycle',
      snapshots: 7,
    },
    totals: {
      expected_amount: 2250,
      collected_amount: '750.00',
      participants: 6,
      shares: 9,
      hidden_deactivated: 1,
      pending_count: 3,
      pending_amount: 1000,
      verified_count: 1,
      rejected_count: 1,
      unpaid_count: 1,
      unpaid_amount: 250,
    },
    cron: { available: false, job_found: false, last_run_at: null, last_status: null, last_message: null },
  };
}

function overview(mutate: (p: Record<string, unknown>) => void = () => undefined): Overview {
  const p = payload();
  mutate(p);
  return parseOverview(p);
}

describe('parseOverview', () => {
  it('parses the three blocks, numeric strings included', () => {
    const o = overview();
    expect(o.cycle.id).toBe('2026-11');
    expect(o.totals.collected_amount).toBe(750);
    expect(o.totals.pending_count).toBe(3);
    expect(o.cron.available).toBe(false);
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseOverview(null)).toThrow();
    expect(() => parseOverview({})).toThrow();
    expect(() => overview((p) => ((p.totals as Record<string, unknown>).expected_amount = 'x'))).toThrow();
    expect(() => overview((p) => delete p.cron)).toThrow();
  });
});

describe('cycleState', () => {
  it('is red when the cycle does not exist or is not initialized', () => {
    expect(cycleState(overview((p) => ((p.cycle as Record<string, unknown>).exists = false)).cycle)).toBe('notInitialized');
    expect(
      cycleState(overview((p) => ((p.cycle as Record<string, unknown>).initialization_status = 'PENDING_INITIALIZATION')).cycle),
    ).toBe('notInitialized');
  });

  it('is open when initialized and claims are open, closed otherwise', () => {
    expect(cycleState(overview().cycle)).toBe('open');
    expect(cycleState(overview((p) => ((p.cycle as Record<string, unknown>).claims_open = false)).cycle)).toBe('closed');
  });
});

describe('startedBy', () => {
  it('tells the scheduled job from the manual button', () => {
    expect(startedBy(overview().cycle)).toBe('automatic');
    expect(startedBy(overview((p) => ((p.cycle as Record<string, unknown>).initialized_by = 'admin')).cycle)).toBe('manual');
    expect(startedBy(overview((p) => ((p.cycle as Record<string, unknown>).initialized_by = null)).cycle)).toBe(null);
  });
});

describe('cronLine', () => {
  it('only reports what the table says, never "healthy"', () => {
    expect(cronLine(overview().cron)).toBe('unavailable');
    const cron = (patch: Record<string, unknown>) =>
      cronLine(overview((p) => Object.assign(p.cron as Record<string, unknown>, patch)).cron);
    expect(cron({ available: true, job_found: false })).toBe('notScheduled');
    expect(cron({ available: true, job_found: true })).toBe('noRuns');
    expect(cron({ available: true, job_found: true, last_run_at: '2026-11-21T10:00:00Z', last_status: 'succeeded' })).toBe('lastRun');
  });
});

describe('mapAdminError', () => {
  it('maps the admin RPC messages', () => {
    expect(mapAdminError({ message: 'Claim cannot be verified because status is VERIFIED.' })).toBe('alreadyHandled');
    expect(mapAdminError({ message: 'Claim cannot be rejected because status is REJECTED.' })).toBe('alreadyHandled');
    expect(mapAdminError({ message: 'This payment has already been reversed.' })).toBe('alreadyHandled');
    expect(mapAdminError({ message: 'Payment claim not found.' })).toBe('notFound');
    expect(mapAdminError({ message: 'Verified payment not found.' })).toBe('notFound');
    expect(mapAdminError({ message: 'Rejection reason is required and must be at least 5 characters.' })).toBe('reasonShort');
    expect(mapAdminError({ message: 'Reversal reason is required and must be at least 5 characters.' })).toBe('reasonShort');
    expect(mapAdminError({ message: 'Rejection reason exceeds maximum permitted length (1000 characters).' })).toBe('reasonLong');
    expect(mapAdminError({ message: 'Unauthorized: Administrative privileges required.' })).toBe('notAdmin');
    expect(mapAdminError({ message: 'Capacity violation: total shares 4001 exceeds 4,000.' })).toBe('capacity');
  });

  it('falls back to network and generic', () => {
    expect(mapAdminError({ message: 'Failed to fetch' })).toBe('network');
    expect(mapAdminError({ message: 'something else' })).toBe('generic');
    expect(mapAdminError(undefined)).toBe('generic');
    expect(mapAdminError(null)).toBe('generic');
  });
});

describe('parseBulkResult', () => {
  it('parses the RPC result', () => {
    expect(parseBulkResult({ requested: 3, succeeded: 2, skipped: 1, skipped_ids: ['a'] })).toEqual({
      requested: 3,
      succeeded: 2,
      skipped: 1,
      skippedIds: ['a'],
    });
  });

  it('rejects unexpected shapes', () => {
    expect(() => parseBulkResult(null)).toThrow();
    expect(() => parseBulkResult({ requested: 1 })).toThrow();
    expect(() => parseBulkResult({ requested: 1, succeeded: 1, skipped: 0, skipped_ids: [1] })).toThrow();
  });
});
