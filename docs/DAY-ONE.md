# The 250 Challenge: day-one sheet for the Trust officer

Al Athariya Educational Trust. Keep this page where you work. Fill in the blanks (____) before launch.

**Status:** draft, written 23 Nov 2026. Items marked **(check on the day)** can only be confirmed on the real site and were not tested before.

## 1. Where things are

| What | Value |
|---|---|
| Public site | https://donate.almarkazulathari.com (check on the day: the address works and shows a padlock) |
| Practice site (staging) | https://____________________.pages.dev (not for real donors) |
| Admin login | the Login page of the site, with the admin phone number ____________________ |
| Admin first password | given to you in person by ____________________; the site asks you to choose a new one at the first login |
| Trust office number (shown to donors for password help) | ____________________ |
| UPI ID donors pay to | ____________________ |
| Who controls the domain name (DNS) for almarkazulathari.com | ____________________ (they must add the record for the site; check on the day) |

Write the admin password nowhere on this page.

## 2. First thing: the statement check (must be done before the site is announced)

Verification works only by comparing a claim with the **account statement**. So before launch:

1. Pay Rs 1 (or the smallest amount allowed) by UPI to the Trust's UPI ID from a personal phone, with a short note in the payment.
2. Look at that payment in the statement of the account that is live at launch: ____________________.
3. Tick what the statement shows:
   - [ ] the **amount**
   - [ ] the payer's **name**
   - [ ] the **UTR** (the 12-digit transaction number)
   - [ ] the **note** that was typed with the payment
4. If the name or the UTR is missing, tell the developer before launching. If only the note is missing, launch can go on: the 6-letter donor code is a hint for you, never proof.

Date checked: ____________  By: ____________

## 3. Every day (about 10 minutes)

1. Open the site, log in as admin, open **Payments**. The list shows this month's payments waiting for review ("Pending").
2. For each pending payment, open the account statement and check, in this order: the **amount** is the full amount, the **UTR** is there, the **payer name** is sensible for that donor. The donor code (6 letters) in the note only helps you find the line; it never proves a payment.
3. If it matches: **Verify**. If it does not: **Reject** and write a reason the donor can understand. The donor **reads this reason** on their own screen. Never write anything private in it.
4. Use bulk verify only after you have checked every single line in the statement.
5. If a payment was verified by mistake: **Reverse** it, with a reason. Reversing a payment of an earlier month shows an extra warning; read it.
6. If a red box at the top says payments from **earlier months are still waiting**, press "Open them in History" and handle them the same way. They do not appear in the normal list after the month changes.

## 4. Once a month

- **1st of the month.** The new month starts by itself about midnight (India time). Open **Dashboard**: the cycle card must show the new month as started. If the card is red, press **Start this month now** and tell the developer. Until it has started, donors see "This month's payments open shortly".
- **10th: due date.** There are **no automatic reminders** in this version. Chase unpaid donors by phone. The Dashboard shows how many are unpaid.
- Unpaid donors stay active in the next month. Nothing is deactivated automatically.

## 5. Rare actions (read the screen before pressing)

- **Reset password** (a donor forgot it): first confirm who is calling by calling **back** on the number on file. The site shows a temporary password **once**. Read it out or copy it; leave the screen and it is gone. The donor must choose a new one at the next login.
- **Release login** (someone registered another person's phone number): the screen first shows what will happen. Pending payments must be handled first. Verified payments need the extra confirmation. Use it only for a number taken by the wrong person.
- Never share the admin password. There is one shared admin login, so every action is recorded under the same name.

## 6. If something is wrong

| Problem | What to do |
|---|---|
| Donors cannot pay, or the Dashboard cycle card is red | Press **Start this month now**. If it stays red, call the developer. |
| The site does not open | Wait 5 minutes and try on mobile data. Then call the developer. |
| Donors cannot pass the security check on login or sign-up | They can press "Try the security check again", switch off an ad or content blocker, or try another browser. If many are stuck, call the developer. |
| A donor says they paid but the claim is missing | Ask for the UTR and the time. Search the UTR on the Payments page (All) and in History. Do not verify anything you cannot see in the statement. |
| Money in the statement with no claim | Write down the date, amount, UTR and payer name. There is no screen for unmatched payments yet; ask the donor to submit their claim. |

## 7. Weekly checks (only if the project stays on the free hosting plan)

The free plan of the database host pauses a project after about 7 days of low activity and keeps no automatic backups. A paused project means nobody can pay, and the monthly start does not run. If the Trust upgraded to the paid plan before launch, tick here and skip this section: [ ] upgraded on ____________.

Every week, on ____________ (day):

1. [ ] Open the public site and the admin Dashboard. Opening them counts as activity. If the site shows an error, check the host's dashboard for a "paused" message and press **Restore**. Call the developer.
2. [ ] The developer takes a backup (`supabase db dump`), keeps it **encrypted** and **off the office computer** (it contains names and phone numbers). Date of last backup: ____________.

## 8. Who to call

| Who | Name | Number |
|---|---|---|
| Developer | ____________________ | ____________________ |
| Trust officer (admin) | ____________________ | ____________________ |
| Trust office (donor help line) | ____________________ | ____________________ |
| The bank, for UPI limits and statements | ____________________ | ____________________ |
| Domain (DNS) contact | ____________________ | ____________________ |

## 9. Go-live checklist (tick on the day)

- [ ] Statement check of section 2 done on the live account, all four items ticked or accepted by the developer.
- [ ] The Trust office number is filled in on the site (the developer changes it in one place).
- [ ] The real UPI ID is set and a Rs 1 test payment arrived in the account.
- [ ] Admin login works, the first-login password change worked, the old password is destroyed.
- [ ] The Dashboard cycle card shows the current month as started.
- [ ] The site address opens on a phone and on a computer with a padlock; opening a page like `/dashboard` directly and reloading it works.
- [ ] The About and Privacy pages were read by the Trust and approved.
- [ ] You know who to call (section 8) and where the weekly checks stand (section 7).
- [ ] Announcement sent only after every box above is ticked.

## 10. What is not in this version

Automatic reminders on the 10th and 15th, push notifications, a donor notification screen, an audit-log screen, unmatched-payment tracking. The admin handles these by phone and by hand for now.
