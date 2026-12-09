# The 250 Challenge: project handoff

> Where docs/decisions-2026-11-17.md differs, that file wins.

Written 17 Nov 2026 from a long working chat. The repo (CLAUDE.md, migrations, tests, docs/design) is the source of truth for code. This file adds the decisions, history and open questions that are not in code. Items marked **UNVERIFIED** were reported by someone but never checked by the person writing this.

Suggested location in the repo: `docs/HANDOFF.md`.

---

## 1. Who and how to work with him

- **Amil**, MCA student and freelance web developer in Kerala, India. Strong on frontend, Firebase and UI/UX. New to Supabase/Postgres, Docker and Claude Code.
- Prefers **concise, directive** answers, complete working code over long explanations, **targeted snippets with explicit placement** (or one full file at a time).
- Writes in **Manglish mixed with English**. Reply in the same mix, keep technical words in English. He often starts a message with `/caveman` (short, terse style).
- Environment: **Windows**, PowerShell, VS Code-based IDE (Antigravity), Docker Desktop with WSL, Node 22.19, Claude Code **desktop app** (Pro account).
- He decides business rules. Do not change confirmed rules without his approval.

## 2. The product

**The 250 Challenge** for **Al Athariya Educational Trust**: a web-first, installable PWA (Android app via Capacitor later).

- 4,000 shares max, ₹250 per share per month, so a monthly target of ₹10,00,000.
- Cycles are calendar months `YYYY-MM`, timezone Asia/Kolkata. Due date the 10th. Reminder on the 15th at 10:00 IST.
- Two experiences: **Guest** (no account) and **Registered user**. One shared **Admin** account only (no admin hierarchy, no public admin sign-up).
- The money moves by **UPI outside the app**. Users report "I paid"; the admin verifies against the real bank/UPI record.

### Confirmed business rules (do not change without approval)

1. **Guest dashboard** is the landing page after the splash for a visitor who is not signed in (a signed-in visitor goes to their own home; decisions item 51). It shows aggregate stats only (shares taken, remaining, participants, target).
2. **Guest donation** = anonymous one-time UPI handoff (₹10, 20, 30, 50, custom). No login, no name/phone, **no database records**, no admin verification, not counted in totals. Opening or returning from a UPI app is **never** proof of payment.
3. **Login** = phone + password. **Signup** verifies the phone by SMS OTP. **Forgot password** = SMS OTP. OTP is not a login method.
4. **One login (one phone) can manage many donor profiles** (family members share a number). Each profile has its own shares, monthly status, claims and active flag. Deactivating one never affects another.
5. **Monthly payment = the full committed amount only. No partial payments.** Statuses: NOT_PAID, PENDING, VERIFIED, REJECTED (REVERSED exists internally). One PENDING/VERIFIED claim per profile per cycle; rejected claims can be resubmitted. Transaction reference is optional, unique when given.
6. **Deactivation:** full amount verified this month → effective next month; unpaid → effective now; PENDING claim → blocked. **Reactivation** takes effect in the current month, checks capacity, never changes snapshots; if already verified this month, no extra payment.
7. **Share change** (stepper in settings): takes effect **this month** if the profile has no PENDING/VERIFIED claim this cycle; otherwise **next month**. An increase is rejected when the campaign is full (4,000) or lacks enough remaining shares (no partial allocation). Decrease minimum is 1 (use deactivate to stop). Salary is not product logic; people change shares for their own reasons.
8. **Users see only their own current-month status.** No payment history for users. Admin sees full history.
9. Public statistics are aggregate only.
10. **Removed from scope (do not rebuild):** waitlist, guest-donation tables/records, profile-link requests, transaction-reference registry, partial payments, bank-transfer option (deferred; may return if the client asks), WhatsApp/SMS reminders (SMS only for OTP).
11. Bank account details are **never shown in the UI**. Payment instructions are UPI only.
12. An **About page** is wanted later (Trust details to be provided). Footer shows "About" as plain text for now.

## 3. Stack and versions

- Frontend: React 19.3.1, TypeScript 7.0.2, Vite 8.3.8, vite-plugin-pwa 2.0.0, react-router **7.18.5** (8.x needs Node 22.22+, machine has 22.19), @fontsource/outfit, vitest 5.1.0, sharp (icons). Font **Outfit**, green and white.
- Backend: **Supabase** (Auth phone+password, Postgres, RLS, RPC, Realtime, Edge Functions). **No Express/Node backend.** Local Supabase runs in Docker (URL `http://127.0.0.1:54321`). No cloud project created yet.
- Env vars (frontend): `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`. Never put the secret/service-role key in frontend code. `.env.local` is git-ignored; never print it.
- Play Store plan (later): Capacitor wrapper. Needs a privacy policy URL, Data Safety form, an in-app **account deletion** flow (not in spec yet), and **FCM** for push on Android (Web Push does not work in a WebView). Play console account type (personal vs organization) and the testing requirement for new personal accounts must be checked at that time.

## 4. Database state (done and tested locally)

Migrations in `supabase/migrations` (applied in order):

1. `20261103000001_initial_schema`
2. `20261103000002_rls_policies`
3. `20261103000003_functions` (legacy; mostly replaced)
4. `20261107000001_remove_out_of_scope`
5. `20261107000002_profile_lifecycle_and_rls`
6. `20261107000003_revoke_anon_execute`
7. `20261109000001_guest_upi_and_grants`
8. `20261110000001_admin_stats_notifications`
9. `20261110000002_reminders_skip_inactive`
10. `20261111000001_share_change_and_upi_only`

Design decisions that matter:

- `cycle_commitments` (monthly snapshots) are **immutable, insert-only**. Cycles are initialized **for the current month only** (admin or service role, intended to run on the 1st). Same-month share changes use the append-only `cycle_share_adjustments`; effective amount = latest adjustment else snapshot, and every function that reads amounts uses it.
- `commitments.status` is `ACTIVE` or `ENDED`. `commitments.next_shares_count` holds a queued next-month change, applied when the next cycle is initialized.
- `donor_profiles` has `care_of`, nullable phone, `deactivated_from_cycle`. Direct inserts are revoked; profiles are created by RPC.
- Capacity is enforced under a global lock row (`lock_campaign()` on `campaign_admin_settings`).
- **Grant rule:** every new function `REVOKE ALL ... FROM PUBLIC, anon;` then grant only the roles that need it. (Supabase grants EXECUTE to anon by default; this bit once.)

Key RPCs: `register_donor_profile`, `deactivate_donor_profile`, `reactivate_donor_profile`, `get_my_current_status`, `update_donor_profile`, `request_share_change`, `submit_payment_claim`, `verify_payment_claim`, `reject_payment_claim`, `reverse_verified_payment`, `initialize_cycle_commitments`, `get_payment_instructions` (login only, returns UPI ID + QR only), `get_guest_upi_info` (anon), `get_public_campaign_stats` (anon, aggregate jsonb), `is_admin`, admin RPCs (`admin_dashboard_summary`, `admin_list_profiles`, `admin_list_payments`, `admin_payment_history`, `bulk_verify_claims`, `bulk_reject_claims`, `admin_send_notification`, `admin_send_reminders`), `mark_notification_read`.

Behavior notes:

- `admin_send_reminders` skips profiles with a PENDING or VERIFIED claim and deactivated profiles. `reminder_cooldown_hours` exists but is **not enforced**.
- After a **reversal**, the profile may submit a new claim for that cycle but the old reference stays blocked. **UNCONFIRMED by Amil**; confirm with him.
- `update_donor_profile` with a NULL name fails with a raw NOT NULL error (harmless, no friendly message).

Not built yet: cron jobs (cycle init on the 1st, 15th 10:00 IST reminder), Web Push / FCM sender, SMS provider (India DLT registration), `reminder_cooldown_hours` enforcement, **production admin provisioning** (`scripts/setup-dev-admin.mjs` is local only), real-money payment tests, account deletion flow.

## 5. Tests

Files in `supabase/tests`: 01, 02, 03, 06, 08, 09, **09b (race)**, 10, 11, 12. Old 04, 05, 07 were deleted. All reported passing locally after the last migration.

Run one suite (PowerShell, project root; Windows has no `psql`):

```powershell
Get-Content supabase/tests/<file>.sql | docker exec -i supabase_db_the-250-challenge psql -U postgres -d postgres -v ON_ERROR_STOP=1
```

- Each prints `... PASSED.` then ROLLBACK. They need a clean DB (precondition `allocated_shares() = 0`).
- `09b` is a real two-session race on the last shares, driven by `scripts/race-last-share.ps1` using an advisory-lock barrier. It **resets the local DB** and commits data; afterwards run `npx supabase db reset` and `npm run setup:admin`. Last run: PASS, racers released 4.9 ms apart. Its abort path (a racer never arrives) is untested.
- `run_all_tests.sql` is stale and uses `\ir`, which does not work through the docker pipe. A `scripts/run-tests.ps1` loop is a backlog item.
- `supabase db reset` is sometimes flaky on the storage container health check; retry or restart.
- Rule: never say a test passed unless the output shows `PASSED`.

## 6. Frontend state

- **Foundation done:** Vite + React + TS, router with placeholder routes, theme tokens (`src/styles/tokens.css` from `docs/design/DESIGN.md`), PWA manifest and service worker, lazy `getSupabase()` so a missing env shows a "Configuration error" screen instead of a blank page. Brand icons generated by `scripts/generate-icons.mjs`.
- **Guest screens built:** splash `/` then `/home` (since 9 Dec the splash sends a signed-in visitor to their own home instead; decisions item 51). All UI text lives in `src/content/copy.ts` (mockup texts were placeholders and must not be copied). Banned words in copy: waqf, 80G, bank, Phase, Cohort, automated, deduction, receipt, and any payment-success wording for guests. Custom guest amount min ₹10, max ₹1,00,000 (defaults chosen by the assistant, not from the spec). No storage, cookies or tracking on `/home`.
- Typecheck, build and 27 unit tests (amount, format, upi) reported passing. The owner said the screens looked fine in the browser; **confirm everything is committed with `git status`**. Offline `/home` after install was not verified (embedded browser could not register a service worker).
- **Auth screens: planned, not built.** A detailed plan was reviewed and approved in principle (see section 9). The only extras agreed: both `+91` and no-plus keys for every test OTP number in `config.toml`, and a "complete registration" form on `/dashboard` for a verified user without a profile.
- Placeholders remain for `/login`, `/signup`, `/dashboard`, `/settings`, `/admin`. Real dashboard, settings (share stepper), profile switcher, admin screens, notifications UI are not built.

### Design

- `docs/design/` has 11 mockup PNGs: admin-dashboard, admin-payments, deactivated-user-dashboard, edit-profile, guest-dashboard, login, select-donor-profile, settings, signup, splash, user-dashboard. Use them for **layout and style only**.
- Mockup features that are **out of scope**: share waitlist, "Register Offline Donor", "Bank Statement Sync", Paused status, Phase/Cohort labels, auto-deduction, SMS/WhatsApp notices, cash/NEFT, voluntary ₹100 option, per-row accept toggles.
- Missing screens to design from the same style: signup OTP, forgot password, add family member, UPI payment screen (QR/UPI ID), admin notifications and bulk actions, admin profile detail, payment history.
- DESIGN.md lists measured colors (approximate) and sizes. If a size or color is missing, ask instead of inventing.

## 7. The UPI problem (most recent, still open)

**What happened:** Amil's separate Quran donation app used a direct `upi://pay` link to a **personal** UPI ID (receiver name was an individual). A test payment of ₹5 in a UPI app failed with "bank limit exceeded, money not debited". The payer bank shown was Axis. An experienced contact had warned that this method breaks. The cause is **not proven from one test**.

**What public evidence suggests (forum and developer reports, not official docs):**
- Deep-link payments to a personal-type VPA often fail with a limit/security style message, while paying the same VPA directly or by scanning a QR works. Merchant/business VPAs are reported to work.
- Some "limit exceeded" errors come from a malformed link, so our link format must also be tested on real phones (`am` with 2 decimals, proper encoding; `%20` not `+` for spaces is already implemented).
- Google's support page says verified merchants show a green tick next to the banking name; higher limits apply only to NPCI-verified merchant categories.

**Reference app (Yaqeen):** uses a **UPI ID + a QR generated per amount + Save QR image + Copy**, with manual office verification ("added after a day or two"). They reportedly moved to this after hitting the same issue (secondhand, **UNVERIFIED**).

**The Trust's existing UPI ID** (on its poster) has the Trust's name, but whether it is a **business/merchant VPA or a personal-type VPA is unknown**. Ask the bank. Do not use the phone-number-based GPay handle from the poster in the app.

**Proposal awaiting Amil's approval ("QR-first"):**
1. For guests and for the monthly Contribute screen, show a **QR generated in the browser** from the UPI link (amount embedded), the UPI ID with Copy, and **Save QR image**.
2. Keep "Open UPI app" as a **secondary** button, only if real tests pass with the Trust's VPA.
3. "Did you pay?" then "Yes, I Paid" then PENDING then admin verify stays unchanged.
4. This changes the spec line "system opens the UPI app" into "QR / UPI ID / app link". **Needs his explicit approval.**

**Real-money test gate (₹10 each, Trust VPA, before launch):**

| Test | GPay | PhonePe | Paytm |
|---|---|---|---|
| QR scan with amount (phone A) | | | |
| Link tap from Chrome (phone A) | | | |
| QR scan (phone B, different bank) | | | |
| Link tap (phone B) | | | |

Other options if the Trust cannot get a merchant VPA: a payment gateway with automatic confirmation (fees, KYC, changes the "no gateway" spec), or QR + UPI ID + manual verification only.

Pending answers from Amil: approve QR-first and the spec change; get the VPA type from the bank; whether he wants a throwaway test page (not committed) that builds a link and QR from a typed VPA for the phone tests.

Do not tell users "bank limit" in error copy (it is a guess). Suggest trying another UPI app or the QR/UPI ID.

## 8. How Claude Code is being used (working method)

1. Start in **Plan mode**: read CLAUDE.md and the relevant files, output a plan, make **no edits**, wait for the word `approved`.
2. Amil pastes the plan back to the reviewing chat; changes are listed and sent as an approve string ("approved, with changes: ...").
3. Phase 2 in **Ask permissions** mode: write files, run migrations/tests, report real output. Claude does **not** commit; Amil commits after reviewing `git status`.
4. Rules in every prompt: never print `.env.local` or keys; never say tested unless output shows PASSED; stop and report a real bug instead of silently patching; do not add tables or features outside the spec.
5. For versions: print `npm view` output first and stop on a mismatch.
6. Amil verifies in the browser himself (Claude Code cannot see screens).

Practical gotchas learned:
- Git diff opens a pager: press `q`, or use `git --no-pager`.
- PowerShell `$env:X=''` **deletes** the variable (Vite then falls back to `.env.local`). Use a single space to blank it.
- Service workers cache across builds; use incognito or unregister between builds.
- Edit applied migrations never; add a new migration.
- Windows CRLF warnings from git are harmless.

## 9. Auth plan (approved in principle, not implemented)

- Signup (two steps): form (name 3 to 100 in the client, the server accepts 2 (decisions item 46), optional care_of, Indian mobile normalized to +91XXXXXXXXXX, password min 6 for donors (decisions item 44), shares stepper with max = remaining shares, computed monthly amount, required commitment checkbox) then `auth.signUp`, then OTP step (`verifyOtp`, resend after 60 s), then `register_donor_profile`, then `/dashboard`. If capacity runs out after OTP, keep the account and show a notice.
- Login: `signInWithPassword`, then `is_admin()` RPC: admin to `/admin`, others to `/dashboard`.
- Forgot password: `signInWithOtp` with `shouldCreateUser: false`, verify OTP, `updateUser`, sign out, back to `/login`. Same generic message for unregistered numbers.
- `AuthProvider` (state only in `onAuthStateChange`; load `is_admin` in a separate effect), guards `RequireAuth`, `RequireAdmin` (fail closed), `RedirectIfSignedIn` (decide once on load so OTP sessions do not eject the user mid-flow).
- Local dev: the dummy SMS provider cannot send, so signup/forgot-password work only for numbers listed under `[auth.sms.test_otp]` in `supabase/config.toml` (code `123456`). `919000000000` is already the dev admin. Set `minimum_password_length = 6` (donor minimum, decisions item 44; the admin's 10 is a client-side rule). Restart Supabase after config changes.
- Real SMS provider (India, DLT registration) is still undecided and is the biggest launch blocker for OTP.
- Auth does not depend on the UPI decision and can proceed.

## 10. Open decisions and next steps, in order

1. Amil: approve or change **QR-first payments** and the spec wording; confirm the VPA type with the bank; run the ₹10 test matrix.
2. Implement the auth plan (Plan mode first), then browser-test with local test OTP numbers.
3. User dashboard, settings (share stepper with the rules above), profile switcher, deactivate/reactivate UI.
4. Admin screens (roster, verification ledger, bulk actions, notifications).
5. Cron jobs, Web Push or FCM sender, reminder cooldown.
6. About page content, privacy policy, account deletion flow, Play Store prep with Capacitor.
7. Production Supabase project, `supabase link` + `db push`, production admin provisioning (not the dev script), real SMS provider.
8. Backlog: `scripts/run-tests.ps1`, friendly NULL-name message in `update_donor_profile`, duplicate png entries in the service worker precache, `npm audit` (6 dev-tool issues via workbox-build; do not run `audit fix --force`), push the repo to a private remote (commits are local only).

## 11. Starter message for the new account

> Read `docs/HANDOFF.md` and `CLAUDE.md` first. Then read `docs/design/DESIGN.md`, `src/content/copy.ts` and the latest migration. Summarize the current state in 10 lines and list open decisions. Do not edit anything. We work in Plan mode first and I will type `approved`. Reply in short Manglish mixed with English. Never print `.env.local` or keys.
