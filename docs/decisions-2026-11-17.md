# Decisions, 17 Nov 2026 (addendum to PROJECT_HANDOFF.md)

Where this conflicts with PROJECT_HANDOFF.md sections 7, 9, 10, this file wins. Last updated 20 Nov 2026. Amil approved items 1 and 2 and the 20 Nov payment changes in chat. The open list still needs his input.

## 1. Payments: QR-first, no gateway, no link button

- **Approved:** Contribute screens (guest and monthly) show a QR with the amount embedded and the UPI ID with Copy. On a phone (max-width 600px) the steps text and a primary "Save QR image" button come first, then "Or pay to this UPI ID and enter the amount." On desktop: "Scan with any UPI app." There is no `upi://pay` link button.
- **1b. "Open UPI app" (link tap): DROPPED on 20 Nov 2026.** Amil's standing rule: keep a link button only if it works, otherwise QR + UPI ID only. The link tap failed in three UPI apps, so the button and `VITE_SHOW_UPI_APP_BUTTON` are removed from code. `upi://pay` is now only the QR payload. If a future bank VPA passes the link test, the button can come back from git history.
- **No payment gateway.** Amil dropped it because it needs KYC/business documents.
- **Evidence gathered:**
  - Poster QR decoded: `pa=qr.alathariya@sib`, `mc=8299`, `orgid=159059`, with a bank `sign=`. Signed merchant-style QR from South Indian Bank (SIB).
  - Amil's earlier Quran app used a personal GPay VPA (`...@okhdfcbank`); its QR carries no `mc` and no `sign`. Its `upi://pay` "Pay now" failed ("bank limit exceeded", Rs 5). Cause not proven.
  - 17 Nov 2026: Rs 10 paid to `qr.alathariya@sib` from GPay (payer Bank of Baroda) completed; method not stated.
  - 19 Nov 2026, FAIL: generated `upi://pay` link (`pa`, `pn`, `am=10.00`, `cu=INR`, `tn=The 250 Challenge`; no `mc`, `orgid`, `sign`) in GPay, payer Axis Bank. Payee name resolved, then "Receiver's UPI ID or VPA is not available."
  - **20 Nov 2026 results (Rs 1 tests):**
    - T1 signed poster QR scan: PASS (GPay).
    - T2 our app's QR (amount embedded) scanned from the laptop screen: PASS in GPay and Supermoney, with and without the note.
    - Link tap in GPay, Supermoney, BHIM: FAIL in all three. Supermoney (payer Bank of Baroda): "Payment to this UPI ID or QR is not permitted. Request another A/c or QR from the receiver to retry." UPI reference ID `669065322343`, 20 Nov 9:30 AM. Failing payers: Axis Bank, Bank of Baroda.
    - T6 same phone, Save QR then scan from the gallery: PASS (reported by Amil).
    - T7 same phone, Copy UPI ID, pay to the UPI ID, type the amount: PASS (reported by Amil).
    - In both T6 and T7 the UPI note is NOT filled automatically.
  - **Reading (not proven):** the same VPA and amount pass when started as a QR (camera or gallery) or typed, and fail when started by a link, so the block depends on how the payment starts, not on amount, note or payer bank. Probable cause: the bank side allows this VPA for QR-initiated payments only. Only the bank can confirm. A gateway vendor page says browser deep links to unverified merchant handles often fail and that signed intent payloads via merchant onboarding avoid it (vendor claim, not SIB-specific).
  - A shield icon next to "Banking name" is NOT proof of a merchant VPA; the personal VPA showed it too.
- **Do not use** the GPay phone-number handle printed on the poster.
- **1c. Payment reference (registered users only), built 20 Nov, not committed at time of writing:**
  - Each donor profile gets a stable 6-character `payment_ref` (alphabet without I, L, O, 0, 1; unique; cannot change after it is set). Assigned by an AFTER INSERT trigger (nullable column, so the generator can retry on a collision). Migration `20261120000001_profile_payment_ref.sql`, SQL test 14.
  - Registered payment panel shows "Payment reference" with Copy and "Add this in the UPI note (optional, helps us verify faster)". The QR `tn` for registered users is `The 250 Challenge <ref>`. Guests have no reference and keep the generic `tn`.
  - Reason: the note does not auto-fill when paying from the gallery or by UPI ID, so the user pastes it if they want to.
  - **Rule: the reference and the UPI note are hints for the admin, never proof.** Anyone can type any reference. Verification is by bank statement (amount, UTR, payer name). A matching reference never auto-approves.
  - Claim form: the UPI transaction ID field is optional but prominent, label "UPI transaction ID (12 digits)", hint says it is also called UPI Reference ID (Supermoney uses that label). `admin_list_payments` returns the reference next to the UTR.
  - Saved QR: PNG at least 800px, white background, 4-module quiet zone; file name includes the amount and, for registered users, the reference (e.g. `250-challenge-750-XTFZ3K.png`). iOS note: a blob download goes to Files, not Photos; not fixed yet.
- **Claim form (unchanged):** the optional reference matches the bank statement UTR.
- **Error copy:** never say "bank limit". Suggest another UPI app, or the QR / UPI ID.
- **Questions for the bank (SIB), still to ask:** (1) `qr.alathariya@sib` works for QR scan but `upi://pay` link payments fail with "Payment to this UPI ID or QR is not permitted" (ref `669065322343`): is this VPA QR-only, and can link payments be enabled? (2) Is it a registered merchant VPA (MCC 8299)? (3) Per-transaction and daily limits? (4) Does the statement or dashboard show payer name, UTR and the note/remark?
- **New bank account (HDFC), 20 Nov:** the Trust officer says an HDFC account is about 90% complete. Not assumed to fix link payments. The UPI ID is one DB row (`payment_instructions.upi_id`), so switching VPA is a config change. Before the poster QR is replaced: test Rs 1 with our QR scan, gallery scan and link tap in GPay/PhonePe/BHIM. Ask HDFC: which UPI ID and is it a merchant VPA; are website `upi://pay` link payments allowed without a gateway; does the statement show payer name, UTR, note; limits; which product is allowed for a Trust (HDFC's SmartHub Vyapar page lists Individual and Sole Proprietorship on select current accounts, others via branch). Running two banks in parallel means the admin checks two statements; that is the Trust's decision.
- **Still to test (Rs 1 each):** T8 with the new build: registered profile, Save QR (new PNG with the reference in `tn`), scan from the gallery, and a UPI ID payment with the reference pasted; check the SIB statement for payer name, UTR and note on all the Rs 1 payments so far (T1, T2, T6, T7).

## 2. Auth: Option B (no SMS OTP for now)

Reason: SMS OTP in India needs DLT registration (about Rs 5,900 plus Trust documents). Amil does not want document-based setup, and accepts the extra security risk.

- **Signup:** phone + password + name + optional C/o + shares. No OTP step. Supabase phone confirmation off.
- **Login:** phone + password. Unchanged.
- **Forgot password:** no SMS. Login screen says to contact the Trust office. Admin screen gets "Reset password" (sets a temporary password; user must change it at next login). Edge Function `admin-reset-password` (built and checked locally), service role key server-side only, logged in `audit_logs`.
- **Bot control (free):** CAPTCHA (Cloudflare Turnstile) on signup and login, rate limits, Indian 10-digit numbers only (client-side only).
- **Profile cap:** max 10 donor profiles per login (migration `20261118000001_max_profiles_per_account.sql`, SQL test 13). Stops one account from taking all shares in a loop.
- **Feature flag:** `VITE_REQUIRE_OTP`, default off. The OTP code and copy stay behind it so SMS OTP can be switched on later (needs an India SMS provider + DLT) without changing the login flow. The flag path was not run, and with captcha on, OTP resend would need a Turnstile token (not wired).
- **Accepted risks:** anyone can register any number (number squatting); fake signups can block shares; password reset depends on the admin verifying identity by call-back or personal knowledge (single shared admin); only light rate limiting against password guessing. After a reset the old access token stays valid for up to 1 hour (`jwt_expiry` 3600); the refresh token is revoked. Forced password change is soft (flag in `user_metadata`). Money is not affected: payments are UPI and verified by the admin against the bank record.
- **To plan:** an admin action to deactivate or delete a squatted account/profile, so the real owner can register. Do this before launch.
- **Spec rules changed:** rule 3 ("Signup verifies phone by SMS OTP", "Forgot password = SMS OTP") is replaced by the above. SMS stays out of scope.

### Local and hosted checks (18 Nov 2026)

- **Local:** phone signup with no SMS provider block fails (`phone_provider_disabled`). Local `config.toml` keeps a dummy Twilio block on, confirmations off. Signup returns a session, login works, a duplicate number gives `user_already_exists`.
- **Hosted (free project, Asia-Pacific region):** with the Phone provider enabled, confirmations off, and dummy Twilio values in the dashboard, signUp returns a session, signIn works, a duplicate number fails with `user_already_exists`. No CAPTCHA token was sent, because hosted captcha is off. Pseudo-email fallback (`91XXXXXXXXXX@phone.invalid`) is not needed. The test user `+919000000099` must be deleted in the dashboard (Authentication > Users).
- **Hosted data API settings chosen:** RLS on new tables on, "Grant API access to new tables automatically" left on for parity with local. Audit grants after migrations are pushed.

### Hosted launch checklist (local `config.toml` does not apply to hosted; confirm each in the dashboard or via the CLI)

1. Phone provider on, phone confirmations off (dummy Twilio values), min password length 8.
2. Turnstile real keys: site key in the frontend env, secret in the dashboard (Authentication > Bot and Abuse Protection). Needs the deploy domain.
3. Rate limits set in the dashboard to match the local values (20/20/5), moderate so one shared Wi-Fi is not blocked.
4. Push migrations (including `20261118000001`, `20261120000001` and `20261120000002`), deploy the `admin-reset-password` Edge Function (service role key comes from the platform), production admin provisioning (not the dev script).
5. Audit table and function grants, then decide whether to turn off auto-grant.
6. Trust office number in `copy.ts`.
7. Run `supabase/ops/hosted-bootstrap.sql` once (edit the real UPI ID first; it refuses to run with the placeholder). `supabase db push` does not run `seed.sql`, so without it the lock row, `campaign_info` and `payment_instructions` are missing and registration, share changes and cycle initialization all fail. Idempotent; to change an existing UPI ID later use an UPDATE.
8. Automatic cycle start: enable the `pg_cron` extension, run `supabase/ops/schedule-cycle-cron.sql` (job `ensure-current-cycle`, every 15 minutes, calls `ensure_current_cycle()`), and run `select public.ensure_current_cycle();` once at go-live. Without a cycle row `can_pay` is false for everyone. It is an ops file, not a migration, so local tests keep an uninitialized cycle.
9. Monitoring: on the 1st of every month check `select status, return_message, start_time from cron.job_run_details order by start_time desc limit 5;`. A failing job only retries silently; nobody is notified.
10. Free Supabase projects pause after a period of inactivity, and cron does not run while the project is paused. Check the plan before launch; a paused project means no new cycle and nobody can pay.
11. **Run `supabase/tests/16_grants_guard.sql` on hosted** in the SQL editor after pushing the migrations, and again after any change to the "Grant API access to new tables automatically" setting. It only reads the catalog and rolls back, and must print `Test Suite 16: grants guard checks PASSED.` (it needs one free share and creates throw-away rows inside its rolled-back transaction).
12. **Data API settings (dashboard):** the Data API exposes the `storage` and `graphql_public` schemas although the app uses neither Storage nor GraphQL. Remove them from the exposed schemas (Project Settings > Data API) so only `public` is exposed; `supabase/config.toml` `[api] schemas` is local only.
13. **`admin-reset-password` was tested locally with `--no-verify-jwt` only** (21 Nov: 401 / 403 / 400 / 404 paths, real admin session, temporary password login, `must_change_password`, audit row all passed; the gateway JWT check itself was not exercised). On hosted, after `supabase functions deploy admin-reset-password`, test it again with a real admin session (login as the admin, POST `{ "profile_id": "<uuid>" }` with that access token). If the gateway rejects the new-style API keys / session token, redeploy with `--no-verify-jwt`: the function does its own `auth.getUser()` + `is_admin()` check and returns 401 / 403 itself, so it is safe without the gateway check.

## 3. CLAUDE.md edits

Done by Claude Code on 18 Nov (stack line, auth line including the 10-profile cap, remaining-work line) and on 20 Nov (payment flow: QR-first, no link button; the reference-is-a-hint rule; tests 13 and 14 added).

## 4. Open items

1. Commit the work in chunks and do not push until the repo is private (new private repo, secret scan of history, change remote, delete the public fork).
2. Before commit: `git diff .gitignore` and `git check-ignore -v .env.local` (`.gitignore` shows modified; confirm `.env.local` is still ignored). Reset `.env.local` to `VITE_SUPABASE_URL=http://127.0.0.1:54321` and delete the old `VITE_SHOW_UPI_APP_BUTTON` line.
3. Re-run SQL race test `09b` (not re-run after the payment_ref trigger).
4. Test T8 and the SIB statement check (section 1).
5. Bank answers: SIB questions and HDFC questions (section 1).
6. Delete hosted test user `+919000000099`.
7. Trust office contact number for password help (`copy.ts` placeholder).
8. Cloudflare Turnstile real keys (needs the deploy domain).
9. Confirm reversal rule (old reference stays blocked after a reversal) from the handoff.
10. Stage 2 Phase A (built 20 Nov, awaiting review): automatic cycle initialization (`ensure_current_cycle()` + the two ops files), dashboard state "This month's payments open shortly.", settings screen with the share stepper. Phase B next: edit profile, add family member, deactivate/reactivate, and the grant clean-up (see item 12). Later the admin screens, including Reset password, payment verification (showing reference and UTR), the squatted-account action and a **cycle status indicator** (current cycle initialized? when, by which source, last cron result, so a silent cron failure is visible).
11. Later: iOS Save QR to Photos via the Web Share API (files), if iPhone users matter.
12. **Grants hardening, 21 Nov (migration `20261121000001`, test 16): done locally, not yet pushed to hosted.** `anon` has no table privileges; `authenticated` can only SELECT `donor_profiles` and `notifications` (RLS own rows); nobody but `service_role` can write, TRUNCATE, REFERENCE or TRIGGER on any table. All writes are SECURITY DEFINER RPCs. EXECUTE is revoked from PUBLIC and anon on everything except the two guest RPCs; `is_admin()`, `current_cycle_id()`, `next_cycle_id()` and `enforce_table_immutability()` are no longer callable by the API roles. Legacy `update_donor_profile(id, name, phone)` is now admin-only (an owner could change `phone_number` through the API before). Default privileges for new objects created by `postgres` give the API roles nothing; defaults of `supabase_admin` cannot be changed by us ("must be member of role supabase_admin"), so test 16 is the guard: it fails on any new table or function without a decision and on any extra grant. Admin screens read through the admin RPCs; a direct admin read of a table needs an explicit GRANT plus a test 16 allowlist entry. The Web Push stage needs an RPC for `push_subscriptions` writes (the user-write RLS policies there are inert now).
13. Business rule 3 (users cannot claim the previous month after the month rolls) is decided by default and kept in one place: `claim_cycle_id()` and `claim_cycle_is_open()` (migration `20261120000002`). Change those two functions if the rule changes.
14. **Done 21 Nov (migration `20261121000004`, tests 06 and 10 updated, not yet committed):** `submit_payment_claim` accepts UPI only; `BANK_TRANSFER` gets "Only UPI payments are accepted. Please pay by UPI and try again.", anything else "Payment method is required and must be UPI.". The app always sent UPI. The `payment_claims.payment_method` CHECK constraint is left alone.
15. **B3 (edit profile) length bounds must match everywhere:** the SQL name and C/o limits in `update_donor_profile_details` must equal the client validators (`MIN_NAME_LENGTH` 2, `MAX_NAME_LENGTH` 100, `MAX_CARE_OF_LENGTH` 100 in `src/features/auth/validation.ts`) and `register_donor_profile`. **Resolved in B3 (migration `20261121000002`, test 17):** `register_donor_profile` and `update_donor_profile_details` both enforce name 2 to 100 and C/o up to 100 characters (counted as characters, after trim), equal to the client validators. Test 17 covers 100/101 for both RPCs.
16. **Phase B, 21 Nov (built locally, not committed): B3 edit profile, B4 add family member, B5 deactivate / reactivate.** `update_donor_profile_details(id, name, C/o)` is owner-only (admin and anon refused), audit action `UPDATE_DONOR_PROFILE_DETAILS` with old and new values, phone and `payment_ref` never change, a deactivated profile can still be edited (allowlisted in test 16, tested in 17). Screens: `/settings/profile`, `/settings/add-member` (cap of 10 shown on the Settings row and on a direct visit; "no shares available" replaces the form; a dropped network request checks the profile list before offering a retry, so no duplicate), and the profile-status card in Settings (blocked by a pending claim; verified month stops next month; unpaid stops now; reactivate shows the numbers when shares do not fit; a scheduled deactivation can be cancelled). Rules live in `src/features/settings/lifecycle.ts`, `profiles.ts`, `profileForm.ts` (unit tested).
17. **Open, found while testing B4:** `get_public_campaign_stats` sums the current cycle snapshot with effective amounts, so a profile deactivated mid-month still counts in `shares_taken`, while `register_donor_profile` and reactivation check `allocated_shares()` (active profiles only). After a deactivation whose shares were taken by someone else the public `shares_remaining` can be negative (seen: -2) although capacity is really free. The database gate is correct; only the displayed figure is off. The add-family-member screen clamps it at 0; the signup and guest screens do not. **Fixed (21 Nov, migration `20261121000003`, test 18, not yet committed):** one internal helper `campaign_remaining_shares(p_next)` (clamped at 0) is used by `register_donor_profile`, `reactivate_donor_profile`, `request_share_change` and by the public figure, which is now `LEAST(this month, next month)`. `shares_taken` and the other stats are unchanged. The add-family-member clamp was removed.