# The production version

A version of Nines for many people: accounts, plans, backup, and a server that holds the Claude key.
It has its own bundle ID, `com.maruthgoyal.nines`, so it installs next to the personal app and never touches its data.
Nothing is deployed, and no account has been opened with anyone.

## How it fits together

```
iPhone ── Sign in with Apple ──> Nines server (Backend/, Go) ──> Claude
  │  everything is logged here first     │  accounts, plans, budgets
  └─ backup, a few seconds later ──────> │  encrypted backup        Postgres
App Store and Stripe ── webhooks ──────> │  subscriptions
```

- **The coach still runs on the phone.** The server passes its requests on with the Claude key, refuses anything the
  app doesn't use, and counts what each one costs. It never logs what was said.
- **The phone works offline.** Each change is noted in the same save as the change itself, then sent. A new phone gets
  everything back except photos and files, which aren't backed up.
- **Each person's backup has its own key**, itself encrypted with `MASTER_KEYS`. A stolen database alone is unreadable.
- **Sign in with Apple is the only way in.** No passwords to leak or reset.
- **Before anything goes to Claude**, the app says what and asks. Apple requires that (5.1.2(i)).
- `Tests/Fixtures/contract.json` holds the app and server to the same shapes; both test suites read it.

## Money

| | Monthly | Yearly |
|---|---|---|
| Suggested price | $19.99 | $179.99 |
| Left per month, App Store (15%, Small Business Program) | $16.99 | $12.75 |
| Left per month, Stripe (2.9% + 30¢, 0.7% billing) | $18.97 | $14.43 |
| Most Claude can cost per month | $12.00 | $12.00 |

- So nobody can cost more than they pay, before tax. **At Apple's standard 30%, the yearly plan would lose money
  for someone who uses all of it**, so join the Small Business Program first, or lower `MONTHLY_BUDGET_USD`.
- A trial costs at most about $2 per Apple Account, and deleting the account doesn't start a new one.
  The last reply can go slightly over a limit, since its cost is only known at the end.
- What a normal person uses isn't known yet. Watch `nines_claude_cost_usd_total` and adjust before a big launch.
- Hosting starts around $46 a month: two small Fly machines ($3.69 each) and Managed Postgres ($38), plus storage.
- **In the app, plans are sold through the App Store**, which Apple requires. The Stripe checkout is an extra link that
  shows only on the US App Store, and only with `STRIPE_LINK_IN_APP=1`. Apple takes nothing on those today, but has asked
  the court for 5% (small developers) to 15%. It can be switched off without an app update.

Prices checked 2026-12-25: [Claude](https://platform.claude.com/docs/en/about-claude/pricing), [Stripe](https://stripe.com/pricing),
[Fly](https://docs.fly.io/about/pricing), [Small Business Program](https://developer.apple.com/app-store/small-business-program/),
[Apple's proposed link fee](https://www.macrumors.com/2026/08/13/app-store-fees-apple-link-outs/).

## Try it here

```
cp Backend/.env.example Backend/.env      # fill in MASTER_KEYS and a Claude key
cd Backend && docker compose up --build   # server :8080, Grafana :3000, Prometheus :9090
```

Then run the app in the simulator with `-server http://localhost:8080 -devlogin Sam`, and tap "Sign in for testing".
`Tools/server-test.sh` tests the server against a real Postgres. `Tools/test.sh` tests the app.

## Going live, once

1. **Apple developer site**
   - App ID `com.maruthgoyal.nines` (HealthKit, Sign in with Apple) and `com.maruthgoyal.nines.widgets`.
   - A Sign in with Apple key: `APPLE_SIGNIN_KEY`, `APPLE_SIGNIN_KEY_ID`, `APPLE_TEAM_ID`.
   - Sign in with Apple's server-to-server address: `https://<domain>/webhooks/apple-account`.
2. **App Store Connect**
   - Paid Apps agreement, tax and bank details, then the Small Business Program.
   - A new app record. The name has to differ from the personal app's.
   - Subscriptions `com.maruthgoyal.nines.monthly` and `.yearly` in one group.
   - An In-App Purchase key: `APPLE_STORE_KEY`, `APPLE_STORE_KEY_ID`, `APPLE_STORE_ISSUER_ID`.
   - Server notifications, version 2, for production and sandbox: `https://<domain>/webhooks/appstore`.
3. **Claude Console**: a workspace and key only for this, with a monthly spend limit.
4. **Stripe**, if wanted: two prices, the customer portal, and a webhook to `https://<domain>/webhooks/stripe` for
   `checkout.session.completed` and `customer.subscription.*`.
5. **Host**: `fly launch --no-deploy --copy-config` in `Backend/`, a Managed Postgres with daily backups kept for 30 days
   at most (the privacy page promises that), `fly secrets set` for everything in `.env.example`, then `fly deploy`.
   Any host that runs a container and a Postgres works the same way.
6. Put the address in `Config/App.xcconfig` (`NINES_SERVER`), and set `CLIENT_IP_HEADER` to whatever the host uses.
7. **A lawyer's look** at `/privacy` and `/terms`. They're honest drafts, not legal advice.
8. Point an alert receiver at `Backend/ops/alerts.yml`, and an outside uptime check at `/readyz`.

`MASTER_KEYS`: make it with `nines newkey` and keep a copy outside the host. **Losing it loses every backup.**

## App Store review

- Remove `testFlightInternalTestingOnly` from `Config/ExportOptions.plist`.
- `Tools/release.sh` only sends `main`, so give this version its own repository first.
- App Privacy answers match `App/Resources/PrivacyInfo.xcprivacy`: email, user ID, health, fitness, photos, other
  content and purchases, linked to the person; crash data, not linked. No tracking.
- Reviewers use the sandbox. A sandbox purchase gives trial-sized coach time, so it can't be used to run up a bill.
- In the review notes, say the coach is an AI, where the consent screen is, and that the demo needs no account.
- Already in the app: account deletion, restore purchases, terms and privacy on the plans screen, and a reminder to see a doctor.

## Running it

| What | How |
|---|---|
| Deploy | `fly deploy`. The database is updated first, then machines one at a time. Replies being written get 4 minutes to finish |
| Undo | `fly deploy --image <the one before>`. Database changes only ever add, so older versions keep working |
| Change the master key | Put the new one first: `MASTER_KEYS=2:new,1:old`. Keep the old one: older backups still need it |
| Stop web checkout | `STRIPE_LINK_IN_APP=0` |
| Stop spending | Lower the limit in the Claude Console. The app then says the coach is out for a moment, and logging still works |
| Restore the database | Restore to a new one, point `DATABASE_URL` at it. Phones notice that it's behind and send everything again |
| Practise a restore | Before launch, then every few months |

Alerts cover: the server down, many errors, slow or failing coach replies, Claude refusing the account, fast spending,
billing news failing, stuck jobs, a busy database, and a crashing app.

## Not in it yet

- Push notifications from the server. The personal server is getting them first.
- App Attest, which would prove a request comes from the real app. Budgets and rate limits cap the damage until then.
- Photos in the backup.
- Two phones used at the same moment: the last change wins.
