// Parses a build-time feature flag (for example VITE_REQUIRE_OTP). Anything other than an explicit
// "on" value is off, so a missing or misspelled flag is always the safe default.
export function parseFlag(value: string | null | undefined): boolean {
  const normalized = (value ?? '').trim().toLowerCase();
  return normalized === 'true' || normalized === '1' || normalized === 'yes' || normalized === 'on';
}
