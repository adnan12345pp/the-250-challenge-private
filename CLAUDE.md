# The 250 Challenge: Al Athariya Educational Trust

Monthly contribution platform. 4,000 shares x ₹250 = ₹10,00,000/month. Cycles are YYYY-MM (Asia/Kolkata).

## Stack
React 19 + TypeScript + Vite PWA (frontend NOT started). Supabase: phone+password Auth, Postgres, RLS, RPC, Realtime, Edge Functions. No Express/Node backend. Mobile-first, green/white, Outfit font.

## Confirmed rules (do not change without approval)
- Guests: public aggregate stats + anonymous UPI handoff only. No DB records for guest donations.
- Login = phone + password. Signup verifies phone by OTP. Forgot password = SMS OTP (provider TBD, India DLT).
- One login (phone) manages many donor profiles (family members). Each profile has its own shares, status, claims, active flag.
- Payment is the FULL committed amount only (no partial). Flow: Contribute -> upi://pay link with amount prefilled -> "Did you pay?" -> claim PENDING -> admin verifies/rejects against bank receipt.
- Transaction ID optional; unique if supplied. Statuses: NOT_PAID, PENDING, VERIFIED, REJECTED. One PENDING/VERIFIED claim per profile per cycle; rejected claims can resubmit.
- Deactivate: verified this month -> effective next month; unpaid -> now; pending claim -> blocked. Reactivate effective current month, share capacity checked, snapshots never modified.
- Users see only their own current-month status (get_my_current_status RPC). No payment history for users; admin only.
- Single shared admin (public.admin_account). No waitlist, no guest donation tables, no profile-link requests.
- Reminders: due 10th, reminder 15th 10:00 AM IST (not built yet).

## Database
Migrations in supabase/migrations. Key RPCs: register_donor_profile, deactivate_donor_profile, reactivate_donor_profile, get_my_current_status, submit_payment_claim, verify_payment_claim, reject_payment_claim, reverse_verified_payment, initialize_cycle_commitments (current month only).
- cycle_commitments snapshots are immutable (insert only).
- New functions: REVOKE ALL ... FROM PUBLIC, anon; then GRANT only needed roles.
- Never read secrets from .env.local into output.

## Tests (local Supabase in Docker)
Run one file (PowerShell, project root):
Get-Content supabase/tests/<file>.sql | docker exec -i supabase_db_the-250-challenge psql -U postgres -d postgres -v ON_ERROR_STOP=1
Passing (each run individually, psql printed PASSED): 01, 02, 03, 06, 08, 11.
run_all_tests.sql lists exactly those six; it was rewritten but not yet executed as a whole.
09, 10 are stale (call dropped functions/tables), not in the runner: rewrite or delete.
Real concurrent-session tests not done. Never claim something is tested unless it was actually run.

## Remaining work
1. Scheduled jobs: cycle init on the 1st, 15th 10:00 AM IST reminder, and real Web Push sending (admin_send_reminders only writes notifications + reminder_logs).
2. Rewrite/delete tests 09, 10; run run_all_tests.sql end to end; concurrent-session tests.
3. Frontend (splash, guest dashboard, signup/login, user dashboard, profile switcher, admin).
4. Open design points: reminder_cooldown_hours is not enforced; admin list RPCs have no total_count. admin_send_reminders skips DEACTIVATED profiles (is_active = false, or deactivated_from_cycle <= the reminder cycle).

## Working style
Concise. Targeted changes with file paths. One file at a time. Review existing code before adding anything. Do not add tables/features outside the spec.