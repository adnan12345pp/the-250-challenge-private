# The 250 Challenge: day-one sheet for the Trust officer

Al Athariya Educational Trust. Keep this page where you work. Fill in the blanks (____) before launch.

**Status:** draft, written 23 Nov 2026. Items marked **(check on the day)** can only be confirmed on the real site and were not tested before.

## 1. Where things are

| What | Value |
|---|---|
| Public site | https://donate.almarkazulathari.com (check on the day: the address works and shows a padlock) |
| Practice site (staging) | https://____________________.pages.dev (not for real donors) |
| Admin login | the Login page of the site, with the admin phone number ____________________ |
| Admin first password | given to you in person by ____________________; the site asks you to choose a new one at the first login (at least 10 characters, and long and hard to guess: nothing else protects the admin login) |
| Trust office numbers (shown to donors for password help) | +91 88913 51452 and +91 97478 58438 |
| UPI ID donors pay to | ____________________ |
| Who controls the domain name (DNS) for almarkazulathari.com | ____________________ (they must add the record for the site; check on the day) |

Write the admin password nowhere on this page.

## 2. How to read the statement, and the check on the live account

Verification works only by comparing a claim with the **account statement**.

**What a UPI line looks like (SIB statement, checked on 3 sample payments):**

`UPI/<payer bank>/<12-digit UTR>/<payer name>/<note>/<code>/<payer UPI ID>`

| Part | How to use it |
|---|---|
| **UTR** (12 digits) | The main thing to match. It must equal the UPI transaction ID in the donor's claim. |
| **Payer name** | The name of the **UPI account holder**, not necessarily the donor (a son may pay from his father's account). A **hint only**: a different name is not a reason to reject if the UTR and amount match and the donor explains. |
| **Note** | The statement **cuts the note at about 16 characters** (for example "The 250 Challeng"). When a registered donor pays by **scanning the QR**, the donor's 6-letter code is at the **start** of the note ("K7M4XQ The 250 Challenge"), so it still shows. The donor never sees this code. A guest payment shows only "The 250 Challenge". A payment made by typing the UPI ID has no code (and no note unless the donor typed one): rely on UTR and amount. |
| **Payer UPI ID** | The last part; useful to tell two payers with the same name apart. |

The code in the note is a **hint to find the line, never proof**. Anyone can type any code.

**Status of the check:** done on the SIB account (3 sample rows, format above). **Repeat it on the account that is live at go-live** (the HDFC statement may look different), before the site is announced:

1. Pay Rs 1 (or the smallest amount allowed) by UPI to the Trust's UPI ID from a personal phone, with a short note in the payment.
2. Look at that payment in the statement of the account that is live at launch: ____________________.
3. Tick what the statement shows:
   - [ ] the **amount**
   - [ ] the **UTR** (the 12-digit transaction number)
   - [ ] the payer's **name** (the account holder's name)
   - [ ] the **note**, and where it is cut off (the 6-letter code must still show)
4. If the **UTR** or the amount is missing, tell the developer before launching: verification needs them. If the name or the note is missing, launch can go on: both are hints for you, never proof.

Date checked: ____________  By: ____________

## 3. Every day (about 10 minutes)

1. Open the site, log in as admin, open **Payments**. The list shows this month's payments waiting for review ("Pending").
2. For each pending payment, open the account statement and check, in this order: the **amount** is the full amount, the **UTR** matches the claim. The **payer name** is the account holder, who may not be the donor, so it is a hint only. The donor code (6 letters) at the start of the note, when the donor paid by QR, only helps you find the line; it never proves a payment, and a payment without it is just as valid if the UTR and amount match.
3. If it matches: **Verify**. If it does not: **Reject** and write a reason the donor can understand. The donor **reads this reason** on their own screen. Never write anything private in it.
4. Use bulk verify only after you have checked every single line in the statement.
5. If a payment was verified by mistake: **Reverse** it, with a reason. Reversing a payment of an earlier month shows an extra warning; read it.
6. If a red box at the top says payments from **earlier months are still waiting**, press "Open November 2026" (the month it names), or choose that month in the **Month** box on Payments. Check them against that month's statement, then verify or reject as usual. They count for that month only, never for the current one.
7. **An earlier month is closed.** If you reject or reverse a payment of an earlier month, the donor **cannot** send a new payment for that month in the app, The donor can see the rejection or reversal and your reason in Settings, Payment history, but gets no message about it: tell them yourself.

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
| Trust office (donor help line) | ____________________ | +91 88913 51452, +91 97478 58438 |
| The bank, for UPI limits and statements | ____________________ | ____________________ |
| Domain (DNS) contact | ____________________ | ____________________ |

## 9. Go-live checklist (tick on the day)

- [ ] Statement check of section 2 repeated on the account that is live (SIB was done; HDFC may differ): amount and UTR shown, name and note format written down.
- [ ] Both Trust office numbers on the site were tapped on a phone and ring the right people (Login page, About, Privacy).
- [ ] The real UPI ID is set and a Rs 1 test payment arrived in the account.
- [ ] Admin login works, the first-login password change worked, the old password is destroyed.
- [ ] The Dashboard cycle card shows the current month as started.
- [ ] The site address opens on a phone and on a computer with a padlock; opening a page like `/dashboard` directly and reloading it works.
- [ ] The About and Privacy pages were read by the Trust and approved.
- [ ] You know who to call (section 8) and where the weekly checks stand (section 7).
- [ ] Announcement sent only after every box above is ticked.

## 10. What is not in this version

Automatic reminders on the 10th and 15th, push notifications, a donor notification screen, an audit-log screen, unmatched-payment tracking. The admin handles these by phone and by hand for now.
