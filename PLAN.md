# Invoice Follow-up Autopilot — Build Plan

*Project #2 in a portfolio series. Project #1 is [subscription-tracker](https://github.com/CHAOLIN99/subscription-tracker), whose reminder engine this app reuses. Plan written 2026-12-21. Product name: TBD (see §12).*

## 1. Goal

A web app for **freelancers and small agencies** that chases unpaid invoices for them. You log an invoice once; the app sends polite, escalating reminder emails to the client until you mark it paid.

**Why this one:** 29% of freelance invoices are paid late ([Bonsai](https://www.hellobonsai.com/blog/late-freelance-payment)), and 42% of freelancers have missed their own bills because of it ([Clockify](https://clockify.me/late-invoice-statistics)). Freelancers already pay for tools that help them get paid.

**Success for the MVP:** logging an invoice takes under a minute, and after that the freelancer never has to write a "just following up…" email again. Reminders stop the moment the invoice is paid.

**Portfolio goal:** a live, multi-user SaaS with login, a database with per-user data isolation, scheduled background jobs, transactional email and Stripe billing. Plus it **reuses the reminder engine from project #1**, which shows the engine was designed well.

---

## 2. Key decisions

| Decision | Choice | Why |
|---|---|---|
| Framework | **Next.js (App Router) + TypeScript strict** | One codebase for the dashboard, API routes and the cron endpoint. Same language as #1, so the engine is shared. |
| Database + login | **Supabase** (Postgres + Auth, magic-link sign-in) | Real Postgres, login built in, and Row Level Security for per-user isolation. Magic-link emails go through Resend as custom SMTP, because Supabase's built-in mailer is heavily rate-limited. |
| ORM | Drizzle | Same as #1. |
| Email | **Resend** + React Email templates | Simple API, good deliverability, templates written as React components, test addresses for automated tests. |
| Scheduled job | **Vercel Cron**, once a day | No extra infrastructure. (Vercel's free plan only allows daily cron jobs, which is enough for the MVP.) |
| Payments from clients | The freelancer pastes **their own payment link** (Stripe Payment Link, PayPal, bank details) into the invoice | No money flows through the app, so the MVP needs no payments licence and no Stripe Connect. |
| Billing for the app itself | Stripe Checkout + Customer Portal | Standard and quick. Added in weekend 3. |
| Hosting | Vercel (app) + Supabase (database) | Free tiers cover development and the demo. Vercel's free (Hobby) plan is for non-commercial use, so taking real payments needs Vercel Pro (about $20/month) or another host. Free Supabase projects pause after a week without use. |
| Tests | Vitest (logic), Playwright (end-to-end) | Playwright covers the full "log invoice → reminder sent → mark paid" flow. |

**Not in the MVP:** creating invoice PDFs, detecting client email replies, sending from the freelancer's own domain, accounting-software sync (QuickBooks, Xero), late-fee calculator, teams.

---

## 3. Reusing the reminder engine from #1

The #1 engine answers "given a date, a schedule and today, which reminders are due?". #2 needs the same question, but with reminders **after** a date (due date +3, +7, +14) as well as before.

**Plan:** add one generic function to the engine in the #1 repo, then use it here.

```ts
// packages/reminder-engine (in #1)
latestDueStep(anchorDate: string, offsets: number[], today: string, highestSent: number | null): number | null
// offsets: -3 = 3 days before, 0 = on the day, 14 = 14 days after
// Returns the highest step whose date is on or before today, but only if it is above highestSent.
// Steps below the highest sent step count as used, so an older step is never sent after a newer one.
```

**How #2 gets it:** publish the engine to npm as a public package from the #1 repo (under an npm scope you own (to be created)), and add it here as a normal dependency. A git submodule or copying the code would also work, but a published package is the cleanest story and the simplest setup.

> ⚠️ Changing the engine's public API is on #1's "stop and ask" list. This is the first decision to confirm (§12).

---

## 4. Data model (Postgres)

```ts
users        { id, email, name, businessName, timezone, replyToEmail, plan: 'free' | 'pro', stripeCustomerId? }
clients      { id, userId, name, contactName?, email }
invoices     { id, userId, clientId, number, amountMinor, currency, issueDate, dueDate,
               paymentUrl?, pdfUrl?, status: 'open' | 'paid' | 'void', paidAt?, paused: boolean,
               sequenceId, createdAt }
sequences    { id, userId, name, steps: { offsetDays: number, templateKey: string }[] }
             // default: [0 friendly, +3 gentle, +7 firm, +14 final]; a -3 heads-up step is optional per sequence
templates    { id, userId, key, subject, body }   // body uses {{client}}, {{number}}, {{amount}}, {{dueDate}}, {{paymentUrl}}
reminderSends{ id, userId, invoiceId, stepIndex, status: 'pending' | 'sent' | 'failed' | 'bounced',
               claimedAt, attempts, sentAt?, providerMessageId? }
               UNIQUE (invoiceId, stepIndex)       // the database itself forbids a double send
events       { id, userId, invoiceId, type, at, detail }  // timeline shown on the invoice page
```

**Rules carried over from #1:**
- Money is integer minor units (`amountMinor: 120000` = $1,200.00). No floats.
- Dates are date-only strings. "Overdue", "days late" and "next reminder" are **computed**, never stored.
- Every table has a `userId`. Row Level Security policies (with `WITH CHECK`) make sure a user can only read or change their own rows, and can't attach their invoice to another user's client.
- **RLS only works if queries run as the user.** Drizzle connects as a database role that skips RLS, so every user request runs inside a transaction that first sets `ROLE authenticated` and the user's JWT claims. Only the cron job and webhooks use the privileged connection. The cross-user test is what proves this works.

---

## 5. How a reminder gets sent

The daily job at `/api/cron/send-reminders` (protected by a secret in the `Authorization` header):

1. Load open, unpaused invoices that belong to users in good standing.
2. For each invoice, ask the engine `latestDueStep(dueDate, sequence offsets, today, highest step already sent)`. If the job missed two days, the client gets one email, not three, and an older step is never sent after a newer one.
3. **Claim before sending:** insert the `reminderSends` row as `pending`. If the job crashes or runs twice, the unique constraint stops a second row, so a second email can't be sent.
4. Send the email with the row's id as Resend's idempotency key, then mark the row `sent` with the provider's message id and add a timeline event.
5. **Retries update the same row; they never insert a new one.** A row that is `failed`, or still `pending` 30 minutes after `claimedAt` (a crash between claim and send), is retried on the next run, up to 3 attempts, then the freelancer is alerted. Resend keeps idempotency keys for only 24 hours, so a retry checks the row's status first.
6. **Steps already in the past when an invoice is logged are skipped,** so logging a 10-day-late invoice doesn't immediately fire the "firm" email. The freelancer can press "Send now" instead.
7. Process in small batches and stay under Resend's rate limit (the free plan also caps emails per day).

**Email details:**
- Sent from the app's domain as **"Jane Doe via [App]"**, with `Reply-To` set to the freelancer, so the client's reply goes straight to them. The app's domain needs SPF, DKIM and DMARC set up.
- Each email has a **"Pay now"** button (the freelancer's payment link) and an **"I've already paid"** link.
- "I've already paid" uses a signed, expiring, single-use token. It pauses reminders and asks the freelancer to confirm. It never marks the invoice paid by itself.
- Bounces and spam complaints come back through a Resend webhook, pause that client's invoices, and alert the freelancer.
- The footer names the freelancer's business and has a **"Stop these reminders"** link that pauses the invoice and tells the freelancer.

**Abuse guard:** an app that sends email to people who didn't sign up can be misused for spam. The MVP limits each account to a daily send cap, requires a verified sign-in email, and stops on bounces and complaints.

---

## 6. Screens

1. **Dashboard**: total outstanding, total overdue, and a list sorted by days overdue, with the next reminder date for each.
2. **New invoice**: client (pick or add), number, amount, currency, issue date, due date, payment link, optional PDF link, sequence. Under a minute to fill in.
3. **Invoice detail**: a timeline (created → reminder 1 sent → client says paid → marked paid), buttons for **Mark paid**, **Pause**, **Send now** and **Void**.
4. **Sequences & templates**: edit the wording of each step with a live preview using sample data. Defaults are written to sound polite, not robotic.
5. **Settings**: business name, reply-to email, time zone, billing (Stripe Customer Portal), export everything (CSV), delete account.
6. **Public pages**: landing page, pricing, privacy policy, and the "I've already paid" confirmation page.

---

## 7. Privacy and security

- The app stores the **clients'** names and email addresses, people who never signed up. Keep only what's needed, never log email bodies, and make **Delete account** remove every row.
- Row Level Security on every table, plus a test that signs in as user B and tries to read user A's invoices.
- Secrets (Supabase service key, Resend key, Stripe key, cron secret) only in Vercel environment variables, never in the repo.
- Stripe webhooks are verified with the signing secret.
- The public demo account only sends to Resend's test addresses, so the demo can never email a real person.

---

## 8. Project structure

```
invoice-followup/
├── app/
│   ├── (marketing)/          landing, pricing, privacy
│   ├── (app)/                dashboard, invoices, sequences, settings (signed-in only)
│   ├── paid/[token]/         "I've already paid" page for clients
│   └── api/
│       ├── cron/send-reminders/
│       └── webhooks/{resend,stripe}/
├── src/
│   ├── db/                   Drizzle schema, migrations, RLS policies
│   ├── reminders/            runReminderJob(): the only code that sends reminder emails
│   ├── emails/               React Email templates
│   └── billing/
├── e2e/                      Playwright
├── PLAN.md
└── AGENTS.md                 (CLAUDE.md → AGENTS.md symlink, same standard as #1)
```

**Architecture rules for AGENTS.md:**
1. `runReminderJob()` is the only code that sends reminder emails. Screens and API routes change data; they never send reminders directly.
2. The database blocks double sends (`UNIQUE (invoiceId, stepIndex)`). Never remove it to fix an error.
3. Every query runs as the signed-in user, under RLS. The service key is used only by the cron job and webhooks.
4. Money and date rules from #1 apply.

---

## 9. Milestones

### Weekend 0: setup (≈3 h)
- [ ] Next.js + TypeScript strict + Drizzle + Supabase project + Vercel deployment of an empty page
- [ ] Same agent setup as #1: AGENTS.md with a line budget, `pnpm verify` (typecheck, lint, format, tests, knip, jscpd, agent-docs check), PR template, deep-clean workflow
- [ ] Publish the reminder engine from #1 with `latestDueStep()` (after §12 decision 1)

### Weekend 1: data + dashboard (≈12 h)
- [ ] Magic-link sign-in with Resend as Supabase's custom SMTP
- [ ] Schema, RLS policies (run as the user inside each request's transaction) and the cross-user access test
- [ ] Clients, invoices, mark paid, pause, void
- [ ] Dashboard with outstanding and overdue totals; invoice detail with timeline

### Weekend 2: reminders (≈12 h)
- [ ] Default sequence + templates in React Email, template editor with preview
- [ ] `runReminderJob()` + daily cron + idempotent sends
- [ ] "I've already paid" signed links; Resend bounce and complaint webhook
- [ ] Domain set up with SPF, DKIM and DMARC
- [ ] Playwright: log invoice → move the clock forward → reminder sent once → mark paid → no more reminders

### Weekend 3: billing + launch (≈10 h)
- [ ] Free plan (3 open invoices) and Pro ($8/month) with Stripe Checkout + Customer Portal, in Stripe test mode first
- [ ] Landing page, pricing, privacy policy
- [ ] Demo account with sample data, sending only to test addresses
- [ ] README case study, screenshots, a 60-second demo video

### Later
- Send reminders at 9 a.m. in each client's time zone (needs an hourly job)
- Detect client replies and pause automatically (inbound email)
- Create invoices and PDFs in the app; Stripe Connect so clients pay inside the app
- Late-fee calculator; QuickBooks / Xero sync; send from the freelancer's own domain

---

## 10. MVP is done when

- [ ] Two separate users can sign up, and neither can see the other's data (proven by a test)
- [ ] A logged invoice gets the right reminder on the right day, **exactly once**, even if the job runs twice or misses a day
- [ ] Marking paid, pausing, voiding, or the client's "already paid" link stops further reminders
- [ ] Bounces pause reminders and alert the freelancer
- [ ] Upgrading to Pro works end to end in Stripe test mode
- [ ] It runs live on Vercel with a public demo account that can't email real people

---

## 11. Portfolio payoff

- **Résumé line:** "Built and launched a multi-tenant SaaS (Next.js, Postgres, Supabase) that automates invoice follow-ups, with idempotent scheduled email sending, row-level data isolation and Stripe billing, reusing a date and reminder engine I published from a previous mobile app."
- **Interview stories:** how the app never sends the same email twice, why only the latest due step is sent after a missed run, how a "client says paid" link is made safe, how one engine serves both a mobile app and a web app, protecting the clients' data.
- **Real users:** before weekend 2, follow the doc's validation steps. Post in a few freelancer communities, and do the follow-ups by hand for 3–5 freelancers to learn what wording works.

---

## 12. Open questions

1. **Engine change:** OK to add `latestDueStep()` to the #1 engine and publish it to npm as a public package?
2. **Product name and domain.** The domain is needed for email authentication, so it must be decided before weekend 2 (about $10–15 a year).
3. **Pricing:** $8/month Pro with 3 free open invoices, or another split?
5. **Hosting cost at launch:** Vercel Pro (about $20/month) once real customers pay, or a different host?
4. ~~**Repo:**~~ Decided: separate public repo `invoice-followup`, same agent setup as #1.
