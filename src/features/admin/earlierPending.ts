// Claims still PENDING from an earlier month. When the month rolls they are no longer in the queue of the current
// month, but they are still real payments waiting for the admin: the Payments page says so and opens their month.

import { copy, fill } from '../../content/copy';
import { formatCycleLabel } from '../dashboard/status';
import { isPreviousMonth, parseHistory, type HistoryRow } from './history';

// the history RPC accepts at most 200 rows per call
export const EARLIER_PENDING_LIMIT = 200;

// The Payments queue of one earlier month, where its claims can be verified or rejected
export function earlierPendingLink(month: string): string {
  return `/admin/payments?month=${month}`;
}

export interface EarlierPending {
  count: number;
  // the oldest month that still has one, "2026-10"
  oldest: string | null;
  // more pending claims exist than one call returns: count is a lower bound
  atLeast: boolean;
  // every earlier month that has one, with how many (newest first)
  months: readonly { month: string; count: number }[];
}

export const NO_EARLIER_PENDING: EarlierPending = { count: 0, oldest: null, atLeast: false, months: [] };

// rows: PENDING claims of all months (newest first), total: how many exist in all, current: "YYYY-MM" of now
export function summarizeEarlierPending(rows: readonly HistoryRow[], total: number, current: string): EarlierPending {
  const earlier = rows.filter((row) => row.status === 'PENDING' && isPreviousMonth(row.cycle_id, current));
  const atLeast = total > rows.length;
  if (earlier.length === 0) return atLeast ? { count: 0, oldest: null, atLeast, months: [] } : NO_EARLIER_PENDING;
  const oldest = earlier.reduce((min, row) => (row.cycle_id < min ? row.cycle_id : min), earlier[0].cycle_id);
  const perMonth = new Map<string, number>();
  for (const row of earlier) perMonth.set(row.cycle_id, (perMonth.get(row.cycle_id) ?? 0) + 1);
  const months = [...perMonth].map(([month, count]) => ({ month, count })).sort((a, b) => (a.month < b.month ? 1 : -1));
  return { count: earlier.length, oldest, atLeast, months };
}

// The banner text, or null when there is nothing to say.
export function earlierPendingMessage(summary: EarlierPending): string | null {
  if (summary.count === 0 && !summary.atLeast) return null;
  const text = copy.admin.payments.earlierPending;
  const month = summary.oldest === null ? '' : formatCycleLabel(summary.oldest);
  if (summary.oldest === null) return null; // only possible with a lower bound of 0: nothing useful to name
  if (summary.atLeast) return fill(text.atLeast, { count: summary.count, month });
  return summary.count === 1 ? fill(text.one, { month }) : fill(text.many, { count: summary.count, month });
}

// The raw RPC answer to the summary (kept here so api.ts stays a thin wrapper and this is unit tested).
export function readEarlierPending(data: unknown, current: string): EarlierPending {
  const page = parseHistory(data);
  return summarizeEarlierPending(page.rows, page.total, current);
}
