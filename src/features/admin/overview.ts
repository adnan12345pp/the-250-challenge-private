// Dashboard numbers and the cycle status (admin_cycle_overview).
import { toNumber } from './queue';

export interface CycleInfo {
  id: string;
  exists: boolean;
  initialization_status: string | null;
  is_active: boolean | null;
  due_date: string | null;
  claims_open: boolean;
  is_current: boolean;
  initialized_at: string | null;
  // 'admin' (manual button), 'ensure_current_cycle' (the scheduled job) or null
  initialized_by: string | null;
  snapshots: number;
}

export interface Totals {
  expected_amount: number;
  collected_amount: number;
  participants: number;
  shares: number;
  hidden_deactivated: number;
  pending_count: number;
  pending_amount: number;
  verified_count: number;
  rejected_count: number;
  unpaid_count: number;
  unpaid_amount: number;
}

export interface CronInfo {
  available: boolean;
  job_found: boolean;
  last_run_at: string | null;
  last_status: string | null;
  last_message: string | null;
}

export interface Overview {
  cycle: CycleInfo;
  totals: Totals;
  cron: CronInfo;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function str(value: unknown): string | null {
  return typeof value === 'string' ? value : null;
}

function bool(value: unknown): boolean | null {
  return typeof value === 'boolean' ? value : null;
}

function num(value: unknown, what: string): number {
  const n = toNumber(value);
  if (n === null) throw new Error(`Unexpected response shape: ${what}`);
  return n;
}

export function parseOverview(data: unknown): Overview {
  if (!isRecord(data) || !isRecord(data.cycle) || !isRecord(data.totals) || !isRecord(data.cron)) {
    throw new Error('Unexpected response shape: overview');
  }
  const c = data.cycle;
  const t = data.totals;
  const k = data.cron;
  if (typeof c.id !== 'string' || typeof c.exists !== 'boolean') {
    throw new Error('Unexpected response shape: overview cycle');
  }
  return {
    cycle: {
      id: c.id,
      exists: c.exists,
      initialization_status: str(c.initialization_status),
      is_active: bool(c.is_active),
      due_date: str(c.due_date),
      claims_open: c.claims_open === true,
      is_current: c.is_current === true,
      initialized_at: str(c.initialized_at),
      initialized_by: str(c.initialized_by),
      snapshots: num(c.snapshots, 'snapshots'),
    },
    totals: {
      expected_amount: num(t.expected_amount, 'expected_amount'),
      collected_amount: num(t.collected_amount, 'collected_amount'),
      participants: num(t.participants, 'participants'),
      shares: num(t.shares, 'shares'),
      hidden_deactivated: num(t.hidden_deactivated, 'hidden_deactivated'),
      pending_count: num(t.pending_count, 'pending_count'),
      pending_amount: num(t.pending_amount, 'pending_amount'),
      verified_count: num(t.verified_count, 'verified_count'),
      rejected_count: num(t.rejected_count, 'rejected_count'),
      unpaid_count: num(t.unpaid_count, 'unpaid_count'),
      unpaid_amount: num(t.unpaid_amount, 'unpaid_amount'),
    },
    cron: {
      available: k.available === true,
      job_found: k.job_found === true,
      last_run_at: str(k.last_run_at),
      last_status: str(k.last_status),
      last_message: str(k.last_message),
    },
  };
}

// What the cycle card shows. "notInitialized" is the red state: without a cycle row nobody can pay.
export type CycleState = 'notInitialized' | 'open' | 'closed';

export function cycleState(cycle: CycleInfo): CycleState {
  if (!cycle.exists || cycle.initialization_status !== 'INITIALIZED') return 'notInitialized';
  return cycle.claims_open ? 'open' : 'closed';
}

// Says how the cycle was started, in the words of the copy keys: 'automatic', 'manual' or null (unknown).
export function startedBy(cycle: CycleInfo): 'automatic' | 'manual' | null {
  if (cycle.initialized_by === 'ensure_current_cycle') return 'automatic';
  if (cycle.initialized_by === 'admin') return 'manual';
  return null;
}

// What the cron line may claim. It never says "healthy": a table row is all the API can see.
export type CronLine = 'unavailable' | 'notScheduled' | 'noRuns' | 'lastRun';

export function cronLine(cron: CronInfo): CronLine {
  if (!cron.available) return 'unavailable';
  if (!cron.job_found) return 'notScheduled';
  return cron.last_run_at === null ? 'noRuns' : 'lastRun';
}
