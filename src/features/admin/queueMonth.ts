// Which month the Payments queue shows. The current month is the default; an EARLIER month can be chosen so that a
// claim still waiting after the month rolled can be verified or rejected. Pure functions, unit tested.
import { copy, fill } from '../../content/copy';
import { formatCycleLabel } from '../dashboard/status';
import type { EarlierPending } from './earlierPending';
import { isPreviousMonth, parseMonthParam } from './history';

// ?month=2026-11 -> that month when it is earlier than the current one; anything else -> null (the current month).
export function parseQueueMonth(value: string | null, current: string): string | null {
  const month = parseMonthParam(value);
  return month !== null && isPreviousMonth(month, current) ? month : null;
}

export interface MonthOption {
  // '' is the current month
  value: string;
  label: string;
}

// The choices of the Month selector: the current month first, then every earlier month that still has claims waiting
// (newest first, with how many), plus the month being looked at even when nothing of it is waiting any more.
export function monthOptions(current: string, earlier: Pick<EarlierPending, 'months' | 'atLeast'>, selected: string | null): MonthOption[] {
  const text = copy.admin.payments.month;
  const waiting = new Map(earlier.months.map((entry) => [entry.month, entry.count]));
  if (selected !== null && !waiting.has(selected)) waiting.set(selected, 0);
  const months = [...waiting.keys()].sort((a, b) => (a < b ? 1 : -1));
  return [
    { value: '', label: fill(text.current, { month: formatCycleLabel(current) }) },
    ...months.map((month) => {
      const count = waiting.get(month) ?? 0;
      const label = formatCycleLabel(month);
      if (count === 0) return { value: month, label };
      return { value: month, label: fill(earlier.atLeast ? text.waitingAtLeast : text.waiting, { month: label, count }) };
    }),
  ];
}
