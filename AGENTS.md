# AGENTS.md: invoice-followup

Agent instructions (`CLAUDE.md` is a symlink to this file). Budget: 80 lines, checked in CI by `scripts/check-agent-docs.sh`. Only what the code does not tell you. Scope, data model, milestones and definition of done: [PLAN.md](PLAN.md). Read it before starting a feature; a changed decision updates `PLAN.md` in the same change.

**Optimize for: every reminder goes out on the right day, exactly once, and stops the moment the invoice is paid.**

## What is here

Web app that emails a freelancer's clients polite, escalating reminders about unpaid invoices. Next.js (App Router) + TypeScript strict, Supabase (Postgres + Auth), Drizzle, Resend + React Email, Vercel Cron (daily), Stripe for the app's own billing. Clients pay through the freelancer's own payment link; no client money passes through the app.

**Status:** planning; not scaffolded yet (Weekend 0 in `PLAN.md`). When it is, replace the planned commands with the real scripts and remove this line.

## Commands (planned)

```bash
pnpm install                 # pnpm, not npm or yarn
pnpm verify                  # typecheck + lint + format + Vitest + knip + jscpd + agent-docs budget. Before every commit.
pnpm dev                     # Next.js dev server
pnpm test:e2e                # Playwright: log invoice → advance clock → one reminder → mark paid → no more
pnpm db:migrate              # Drizzle migrations, including RLS policies
sh scripts/deep-clean-due.sh # merged PRs since the last deep clean
```

Layout: `app/` (routes: `(marketing)`, `(app)`, `paid/[token]`, `api/cron`, `api/webhooks`), `src/db`, `src/reminders`, `src/emails`, `src/billing`, `e2e/`.

## Domain rules

1. **One sender.** `runReminderJob()` (`src/reminders/`) is the only code that sends reminder emails. Routes and screens change data; they never send reminders.
2. **Never send twice.** Claim the `reminderSends` row as `pending` before sending; its id is the idempotency key. `UNIQUE (invoiceId, stepIndex)` is the guarantee; never drop or bypass it. Retries update that row, never insert another.
3. **Only the latest due step** (`latestDueStep()`): steps below the highest sent one are used up, and steps already past when the invoice was logged are skipped.
4. **Data isolation.** Every table has a `userId` and RLS with `WITH CHECK`. Drizzle's connection skips RLS, so user requests run in a transaction that sets `ROLE authenticated` and the JWT claims first; the privileged connection is only for the cron job and webhooks. The cross-user test must keep passing.
5. **Money and dates** (same as [subscription-tracker](https://github.com/CHAOLIN99/subscription-tracker)): integer minor units, never floats, never summed across currencies. Dates are date-only strings; overdue, days late and next reminder are computed, never stored.
6. **"I've already paid" links** use signed, expiring, single-use tokens. They pause reminders and ask the freelancer; they never mark an invoice paid.

## Gotchas

- Vercel's free plan runs cron jobs once a day, at an imprecise time. Don't build anything that needs hourly runs without a `PLAN.md` change.
- The cron route must reject requests without the `CRON_SECRET` bearer token; it is a public URL.
- Verify Stripe and Resend webhook signatures against the raw body (`await req.text()`) before parsing JSON.
- Vercel Cron calls the route with GET: mark it `dynamic = 'force-dynamic'` so it is never cached. Vercel's Hobby plan is non-commercial; paying users need Pro.
- Supabase's built-in mailer is rate-limited: magic links go through Resend as custom SMTP.
- Email goes out as "Name via App" from the app's domain with `Reply-To` set to the freelancer. SPF, DKIM and DMARC must pass, or reminders land in spam.
- The demo account may only send to Resend test addresses (`delivered@resend.dev`). Never let it reach a real inbox.

## Model routing

- **Sonnet at least:** `src/reminders/`, the cron route, RLS policies, webhooks, signed tokens, billing, money and date code. A bug there emails someone's client twice or leaks their data.
- **Opus:** changes to the data model, a domain rule above, or the shared reminder engine's API; the security review before launch.
- **Haiku:** marketing pages, forms and CRUD screens that follow an existing pattern, email template wording, docs.

## How to work

- Least code that does the task: no unrequested features, no abstractions for one-time code, no handling for cases that can't happen. Search for an existing helper first; match the surrounding style.
- Comments explain why; no history narration ("now", "fixed", "Step 1"). Delete dead code and docs that no longer match.
- Never weaken or delete a test, lint rule or check to make it pass; never `--no-verify`.
- Context: `.claude/settings.json` makes Claude Code compact at 40%. Finish or hand off the current step before then.
- `pnpm verify` includes dead-code and duplication checkers (knip + jscpd), so slop is caught by a machine, not by reading.
- One change per PR, with the template: verification receipts, what was NOT checked, AI assistance.

## Deep clean (every 3 merged PRs)

`.github/workflows/deep-clean.yml` opens a `deep-clean` issue after every 3rd merged PR; follow [docs/deep-clean.md](docs/deep-clean.md).

## Stop and ask first

- Any change to the data model, the reminder sequence defaults, send caps or the idempotency design.
- New dependencies, new third-party services, or anything that stores more client data.
- Real (non-test) emails, live Stripe keys, domain purchases or any other paid step.
- Features marked "Later" in `PLAN.md`.
