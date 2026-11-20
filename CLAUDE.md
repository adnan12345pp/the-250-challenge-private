# The 250 Challenge: Al Athariya Educational Trust

Monthly contribution platform. 4,000 shares x ₹250 = ₹10,00,000/month. Cycles are YYYY-MM (Asia/Kolkata).

## Stack
React 19 + TypeScript + Vite PWA (guest screens, auth screens and the user dashboard /dashboard (status, profile switcher, QR payment panel, claim) are built; env VITE_SUPABASE_URL, VITE_SUPABASE_PUBLISHABLE_KEY, VITE_REQUIRE_OTP, VITE_TURNSTILE_SITE_KEY). Supabase: phone+password Auth, Postgres, RLS, RPC, Realtime, Edge Functions. No Express/Node backend. Mobile-first, green/white, Outfit font.

## Confirmed rules (do not change without approval)
- Guests: public aggregate stats + anonymous UPI handoff only. No DB records for guest donations.
- Auth, no SMS OTP for now (needs DLT documents): signup = phone + password + name + optional C/o + shares, no OTP; login = phone + password; forgot password = contact the Trust office, admin "Reset password" (Edge Function, service role, temporary password, change forced at next login, logged in audit_logs); CAPTCHA (Turnstile) on signup and login; flag VITE_REQUIRE_OTP (default off) keeps the SMS OTP code for later. Max 10 donor profiles per login. Accepted risks: number squatting, fake signups, admin-dependent resets.
- One login (phone) manages many donor profiles (family members). Each profile has its own shares, status, claims, active flag.
- Payment is the FULL committed amount only (no partial). Flow: Contribute -> QR with amount (phone: Save QR, then scan it from the gallery in the UPI app; UPI ID + Copy as the second option; NO upi:// link button, because tapping the link fails in GPay, Supermoney and BHIM while the same payload scanned as a QR works) -> "Did you pay?" -> "Yes, I Paid" -> claim PENDING (optional UPI transaction ID, 12 digits) -> admin verifies/rejects against the bank statement. The upi:// string is only the QR payload (keeps am and tn).
- Each donor profile has a stable 6-character payment_ref (no I, L, O, 0, 1; set once, never changes; assigned by trigger). Registered users see it in the payment panel and it goes into the QR note (tn); guests use the generic note. payment_ref and the UPI note are hints for the admin, NEVER proof of payment: verification is by bank statement (amount, UTR, payer name). Never auto-approve on a matching ref. admin_list_payments returns payment_ref and reference_no (UTR).
- Transaction ID optional; unique if supplied. Statuses: NOT_PAID, PENDING, VERIFIED, REJECTED. One PENDING/VERIFIED claim per profile per cycle; rejected claims can resubmit.
- Deactivate: verified this month -> effective next month; unpaid -> now; pending claim -> blocked. Reactivate effective current month, share capacity checked, snapshots never modified.
- Share changes (request_share_change): no PENDING/VERIFIED claim this month -> applied now (commitments.shares_count updated, cycle_share_adjustments row, snapshot untouched, no partial allocation); otherwise queued in commitments.next_shares_count and applied by initialize_cycle_commitments. Effective amount for a cycle = latest cycle_share_adjustments row, else the snapshot (used by claims, status, admin views, stats, reminders). register/reactivate also check next-month capacity.
- get_payment_instructions returns UPI only (upi_id, upi_qr_url); bank columns stay in the table, unused.
- Users see only their own current-month status (get_my_current_status RPC). No payment history for users; admin only.
- Single shared admin (public.admin_account). No waitlist, no guest donation tables, no profile-link requests.
- Reminders: due 10th, reminder 15th 10:00 AM IST (not built yet).

## Database
Migrations in supabase/migrations. Key RPCs: register_donor_profile, deactivate_donor_profile, reactivate_donor_profile, request_share_change, get_my_current_status (includes next_shares), submit_payment_claim, verify_payment_claim, reject_payment_claim, reverse_verified_payment, initialize_cycle_commitments (current month only).
- cycle_commitments snapshots are immutable (insert only).
- New functions: REVOKE ALL ... FROM PUBLIC, anon; then GRANT only needed roles.
- Never read secrets from .env.local into output.

## Tests (local Supabase in Docker)
Run one file (PowerShell, project root):
Get-Content supabase/tests/<file>.sql | docker exec -i supabase_db_the-250-challenge psql -U postgres -d postgres -v ON_ERROR_STOP=1
Passing (each run individually, psql printed PASSED): 01, 02, 03, 06, 08, 09, 10, 11, 12, 13, 14.
09 = mutex fail-fast (single session). 10 = boundary/NULL checks for current RPCs. 12 = share changes, effective amounts, next-month capacity, UPI-only instructions. 14 = payment_ref (format, uniqueness, immutability, retry on collision, status and admin list).
Race test: powershell -File scripts/race-last-share.ps1 (PASS on last run: all checks, 2 waiters seen at the barrier, racers left the barrier 4.9 ms apart). Sync is a DB barrier (advisory lock key 424242: a controller session holds it exclusively, both racers block on the shared lock and are released together), not a wall-clock start. The abort path (a racer never arrives) has not been exercised. `supabase db reset` sometimes fails on the local storage container health check; retry it. It RESETS the local DB (npx supabase db reset + npm run setup:admin), commits 09b_race_last_share.sql data, races two sessions for the last 10 shares, and leaves 4000 shares allocated. Run `npx supabase db reset; npm run setup:admin` before the other suites (they need allocated_shares() = 0).
run_all_tests.sql lists 01, 02, 03, 06, 08, 11 only (not 09, 10, 12, 09b); it was rewritten but never executed as a whole.
Never claim something is tested unless it was actually run.

## Remaining work
1. Scheduled jobs: cycle init on the 1st, 15th 10:00 AM IST reminder, and real Web Push sending (admin_send_reminders only writes notifications + reminder_logs).
2. Run run_all_tests.sql end to end (decide whether to add 09, 10); more concurrent-session tests beyond the last-share race (e.g. reactivate vs register).
3. Frontend screens still to build: settings, edit profile, add family member, share stepper, deactivate/reactivate, admin (routes /settings and /admin are guarded placeholders); the admin "Reset password" button for the reset Edge Function; real Turnstile keys; a real-phone scan test of the saved QR in GPay, PhonePe, Paytm, BHIM, Supermoney (not done).
3a. Cycle initialization (cron or admin trigger) is needed before launch: without it can_pay is false for everyone, so nobody can pay.
4. Open design points: reminder_cooldown_hours is not enforced; admin list RPCs have no total_count. admin_send_reminders skips DEACTIVATED profiles (is_active = false, or deactivated_from_cycle <= the reminder cycle).

## Working style
Concise. Targeted changes with file paths. One file at a time. Review existing code before adding anything. Do not add tables/features outside the spec.

Read docs/decisions-2026-11-17.md for current decisions