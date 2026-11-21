# The 250 Challenge: Al Athariya Educational Trust

Monthly contribution platform. 4,000 shares x ₹250 = ₹10,00,000/month. Cycles are YYYY-MM (Asia/Kolkata).

## Stack
React 19 + TypeScript + Vite PWA (guest screens, auth screens and the user dashboard /dashboard (status, profile switcher, QR payment panel, claim) and /settings (share stepper) are built; env VITE_SUPABASE_URL, VITE_SUPABASE_PUBLISHABLE_KEY, VITE_REQUIRE_OTP, VITE_TURNSTILE_SITE_KEY). Supabase: phone+password Auth, Postgres, RLS, RPC, Realtime, Edge Functions. No Express/Node backend. Mobile-first, green/white, Outfit font.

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
- Grants (migration 20261121000001, test 16): anon has NO table privileges; authenticated can only SELECT donor_profiles and notifications; nobody but service_role writes tables (all writes are SECURITY DEFINER RPCs). EXECUTE: PUBLIC none; anon only get_guest_upi_info and get_public_campaign_stats; authenticated only the client and admin RPCs listed in test 16. Every new table or function needs a decision in supabase/tests/16_grants_guard.sql in the same migration (the test fails without it). update_donor_profile(id, name, phone) is admin-only; owners edit name and C/o through update_donor_profile_details (Phase B). New functions: REVOKE ALL ... FROM PUBLIC, anon, then GRANT only what is needed (default privileges no longer hand out EXECUTE, but still write the REVOKE/GRANT).
- Users see only their own current-month status (get_my_current_status RPC). No payment history for users; admin only.
- Single shared admin (public.admin_account). No waitlist, no guest donation tables, no profile-link requests.
- Cycle start: ensure_current_cycle() (idempotent, lock_campaign, Asia/Kolkata month, service_role only) is called by a pg_cron job every 15 minutes. The job is an ops file (supabase/ops/schedule-cycle-cron.sql), NOT a migration, so local tests keep an uninitialized cycle; applying it on hosted is a launch step. Hosted also needs supabase/ops/hosted-bootstrap.sql once (seed.sql is not run by db push). Admin initialize_cycle_commitments stays as the manual fallback. The claim-cycle rule (which cycle users pay for, whether claims are open) lives only in claim_cycle_id() and claim_cycle_is_open().
- Reminders: due 10th, reminder 15th 10:00 AM IST (not built yet).

## Database
Migrations in supabase/migrations. Key RPCs: register_donor_profile, deactivate_donor_profile, reactivate_donor_profile, request_share_change, get_my_current_status (includes next_shares), submit_payment_claim, verify_payment_claim, reject_payment_claim, reverse_verified_payment, initialize_cycle_commitments (current month only).
- cycle_commitments snapshots are immutable (insert only).
- New functions: REVOKE ALL ... FROM PUBLIC, anon; then GRANT only needed roles.
- Never read secrets from .env.local into output.

## Tests (local Supabase in Docker)
Run one file (PowerShell, project root):
Get-Content supabase/tests/<file>.sql | docker exec -i supabase_db_the-250-challenge psql -U postgres -d postgres -v ON_ERROR_STOP=1
Passing (each run individually, psql printed PASSED): 01, 02, 03, 06, 08, 09, 10, 11, 12, 13, 14, 15, 16.
09 = mutex fail-fast (single session). 10 = boundary/NULL checks for current RPCs. 12 = share changes, effective amounts, next-month capacity, UPI-only instructions. 14 = payment_ref (format, uniqueness, immutability, retry on collision, status and admin list). 16 = grants guard (catalog audit of every table, function and default privilege; its meta-test proves it fails on a new table/function without a decision). Test helpers (public._t_*) are created inside each rolled-back test transaction and call ALTER DEFAULT PRIVILEGES ... GRANT EXECUTE TO PUBLIC first, because new functions no longer get PUBLIC EXECUTE and the helpers run after SET ROLE. 15 = ensure_current_cycle (idempotent, access, snapshots, mid-month registration, deactivation, claim-cycle helpers; the IST month boundary is checked by formula, the real clock cannot be faked).
Race tests: powershell -File scripts/race-last-share.ps1 (PASS on last run, 0.9 ms apart) and scripts/race-ensure-cycle.ps1 (two service_role sessions call ensure_current_cycle on an uninitialized cycle: exactly one creates it, PASS, 0.0 ms apart; data file 15b_race_ensure_cycle.sql). Both reset the local DB. Sync is a DB barrier (advisory lock key 424242: a controller session holds it exclusively, both racers block on the shared lock and are released together), not a wall-clock start. The abort path (a racer never arrives) has not been exercised. `supabase db reset` sometimes fails on the local storage container health check; retry it. It RESETS the local DB (npx supabase db reset + npm run setup:admin), commits 09b_race_last_share.sql data, races two sessions for the last 10 shares, and leaves 4000 shares allocated. Run `npx supabase db reset; npm run setup:admin` before the other suites (they need allocated_shares() = 0).
run_all_tests.sql lists 01, 02, 03, 06, 08, 11 only (not 09, 10, 12, 09b); it was rewritten but never executed as a whole.
Never claim something is tested unless it was actually run.

## Remaining work
1. Scheduled jobs: the 15th 10:00 AM IST reminder and real Web Push sending (admin_send_reminders only writes notifications + reminder_logs). Cycle init is built (ensure_current_cycle + ops file) but the cron job must still be applied on hosted.
2. Run run_all_tests.sql end to end (decide whether to add 09, 10); more concurrent-session tests beyond the last-share race (e.g. reactivate vs register).
3. Frontend screens still to build: edit profile, add family member, deactivate/reactivate (Phase B), admin (route /admin is a guarded placeholder); the admin "Reset password" button for the reset Edge Function; real Turnstile keys; a real-phone scan test of the saved QR in GPay, PhonePe, Paytm, BHIM, Supermoney (not done).
3a. Before launch on hosted: run supabase/ops/hosted-bootstrap.sql once, enable pg_cron and run supabase/ops/schedule-cycle-cron.sql, then select public.ensure_current_cycle() once. Check cron.job_run_details on the 1st of each month (free projects pause and cron stops). Without a cycle row can_pay is false for everyone.
3b. Grants hardening is done locally (migration 20261121000001); push it with the hosted migrations, run test 16 on hosted (SQL editor) and remove storage and graphql_public from the exposed Data API schemas in the dashboard. Web Push stage: add an RPC for push_subscriptions writes. Small migration after review: narrow submit_payment_claim to UPI only (it still accepts BANK_TRANSFER).
4. Open design points: reminder_cooldown_hours is not enforced; admin list RPCs have no total_count. admin_send_reminders skips DEACTIVATED profiles (is_active = false, or deactivated_from_cycle <= the reminder cycle).

## Working style
Concise. Targeted changes with file paths. One file at a time. Review existing code before adding anything. Do not add tables/features outside the spec.

Read docs/decisions-2026-11-17.md for current decisions