// Display helpers for the admin screens. Dates are always shown in Asia/Kolkata (the Trust's clock).
import { fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';

const dateTimeFormat = new Intl.DateTimeFormat('en-IN', {
  day: 'numeric',
  month: 'short',
  year: 'numeric',
  hour: 'numeric',
  minute: '2-digit',
  hour12: true,
  timeZone: 'Asia/Kolkata',
});

const dateFormat = new Intl.DateTimeFormat('en-IN', {
  day: 'numeric',
  month: 'short',
  year: 'numeric',
  timeZone: 'Asia/Kolkata',
});

const DASH = '—';

// "2026-11-21T10:10:00Z" -> "21 Nov 2026, 3:40 pm" (IST). Missing or invalid input gives a dash.
export function formatDateTimeIST(iso: string | null): string {
  if (iso === null) return DASH;
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return DASH;
  return dateTimeFormat.format(date);
}

// "2026-11-10" (a date, no time) -> "10 Nov 2026". Missing or invalid input gives a dash.
export function formatDateIST(iso: string | null): string {
  if (iso === null) return DASH;
  const date = /^\d{4}-\d{2}-\d{2}$/.test(iso) ? new Date(`${iso}T00:00:00+05:30`) : new Date(iso);
  if (Number.isNaN(date.getTime())) return DASH;
  return dateFormat.format(date);
}

// "+919876540001" -> "+91 98765 40001". Anything else is shown as stored; missing gives a dash.
export function formatPhone(phone: string | null): string {
  if (phone === null || phone.trim() === '') return DASH;
  const match = /^\+?91(\d{10})$/.exec(phone.trim());
  if (!match) return phone.trim();
  const digits = match[1];
  return `+91 ${digits.slice(0, 5)} ${digits.slice(5)}`;
}

// "1 profile" / "3 profiles": the copy supplies both forms, {count} is filled in.
export function pluralText(count: number, one: string, many: string): string {
  return count === 1 ? one : fill(many, { count: formatNumber(count) });
}

// The two-letter badge on a card ("Amina Khan" -> "AK", "Bilal" -> "B").
export function initials(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  const first = Array.from(parts[0])[0] ?? '';
  const last = parts.length > 1 ? (Array.from(parts[parts.length - 1])[0] ?? '') : '';
  return (first + last).toUpperCase();
}
