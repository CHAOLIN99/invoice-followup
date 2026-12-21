# Invoice Follow-up Autopilot

A web app for freelancers and small agencies that chases unpaid invoices for you. Log an invoice once, and it sends your client polite, escalating reminders until you mark it paid.

> **Status:** planning. See [PLAN.md](PLAN.md) for scope, design and milestones.

## Why

About **29%** of freelance invoices are paid late ([Bonsai](https://www.hellobonsai.com/blog/late-freelance-payment)), and **42%** of freelancers have missed their own bills because a client paid late ([Clockify](https://clockify.me/late-invoice-statistics)). Writing "just following up…" emails is awkward, so people put it off.

## What it will do (MVP)

- Log an invoice in under a minute: client, amount, due date, your payment link
- Automatic reminder emails on the due date, then 3, 7 and 14 days late, each a little firmer, all editable
- Reminders stop as soon as the invoice is paid, paused or voided
- Clients can click "I've already paid", which pauses reminders until you confirm
- A dashboard of what's outstanding and what's overdue

Clients pay through your own payment link (Stripe, PayPal, bank transfer). No client money passes through the app.

## Tech

Next.js + TypeScript · Supabase (Postgres, Auth, Row Level Security) · Drizzle · Resend + React Email · Vercel Cron · Stripe · Vitest · Playwright

Reuses the date and reminder engine from [subscription-tracker](https://github.com/CHAOLIN99/subscription-tracker).
