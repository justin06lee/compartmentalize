<div align="center">

<img src="../assets/compartmentalize.svg" alt="compartmentalize" width="340" />

# compartmentalize · web

**The website, accounts, Sync subscriptions and cloud boards for the Compartmentalize Mac app.**

</div>

---

A Next.js app (App Router, Tailwind) with a Postgres database, made to run on Vercel.

- **Pages:** `/` (landing and download), `/signin` (Sign in with Apple, or a 6-digit code by email), `/account` (plan, subscribe, manage billing, sign out), `/join/<token>` (a friend's invite to a cloud board: opens it in the app), `/mac#<code>` (a Mac's pairing code as a link you can tap on iPhone/iPad; what follows `#` never reaches the server).
- **API for the app:** sign-in handoff (`/api/auth/app/handoff` sends the app back a one-time code on `compartment://auth`; `/api/auth/app/token` trades it for a token the app keeps), `/api/me`, and cloud boards: `/api/boards` (list, create), `/api/boards/<id>` (read, rename, delete or leave), `/snapshot` (the whole board as of some change, uploaded and read in parts), `/ops` (changes: POST adds a batch to the board's numbered line; GET long-polls for everything after a number), `/invite`, `/api/boards/join`.
- **Billing:** Stripe Checkout and the customer portal; `/api/stripe/webhook` keeps each user's plan and status in step.

Making and using cloud boards needs Sync (`$2.99/mo` or `$24/yr`); joining a friend's board needs only a free account, as long as its owner has Sync.

## Running it

```sh
bun install
bun run dev
```

It needs a Postgres database: create one, apply the schema (`psql "$DATABASE_URL" -f db/schema.sql`; it's safe to run again), and put the settings below in `.env.local`. Without `RESEND_API_KEY`, sign-in codes are printed to the server log instead of emailed, which is enough to try things locally.

From the repo root, `make cloudtest` builds and starts all of this against a throwaway database and runs the Mac app's cloud tests against it.

| Setting | What it is |
| --- | --- |
| `DATABASE_URL` | Postgres connection string |
| `APP_URL` | The site's own address, e.g. `https://compartmentalize.vercel.app` (links in emails, invites, redirects) |
| `RESEND_API_KEY`, `EMAIL_FROM` | Sending sign-in codes (Resend), and the From address on a verified domain |
| `APPLE_SERVICES_ID`, `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | Sign in with Apple: the Services ID, team, and a Sign in with Apple key (`.p8` contents). The Services ID's return URL is `<APP_URL>/api/auth/apple/callback` |
| `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET` | Stripe API key, and the signing secret of the webhook pointed at `<APP_URL>/api/stripe/webhook` (events `checkout.session.completed`, `customer.subscription.*`) |
| `STRIPE_PRICE_MONTHLY`, `STRIPE_PRICE_YEARLY` | The two Sync prices |
| `STRIPE_AUTOMATIC_TAX` | `1` to have Stripe work out sales tax |

## Deploying

The Vercel project's root directory is `web/`. Its database is a Postgres from the Vercel Marketplace (Neon), which sets `DATABASE_URL`; apply `db/schema.sql` to it once, and again whenever it changes. Build the Mac app pointed at the deployed address (`make build SYNC_SERVER=https://…`, the default is `https://compartmentalize.vercel.app`).
