# The production version

A version of Nines for many people: accounts, plans, locked backups, and a server that passes chats on to Claude and keeps none of them.
It has its own bundle ID, `com.maruthgoyal.nines`, so it installs next to the personal app and never touches its data.
The server is online, and the app is on TestFlight for its owner only. It hasn't been submitted to the App Store.

## How it fits together

```
iPhone ── Sign in with Apple, chats, photos ──> Nines server (Backend/, Go) ── chats, photos ──> Claude
  │  everything is logged here first     │  passes chats on, keeps none
  │                                      │  accounts, plans, budgets
  └─ locked backup, seconds later ─────> │  boxes it can't open     Postgres
App Store ── webhooks ─────────────────> │  subscriptions
```

- **The coach runs on the phone. The server passes its requests on to Claude and keeps none of them** (`claude.go`). It adds its
  own key, checks what's asked for, and counts the tokens in the reply. `TestNothingSaidIsKept` sends marked words and a marked
  photo, through replies and every kind of failure, and looks for them in the log, the metrics and the whole database.
- **There's a way around the server, switched off.** With `COACH_DIRECT: "1"` in `env.yaml` every phone talks to Claude by itself:
  Apple's App Attest proves to Anthropic that it's the real app on a real phone, and gets it an hour's pass (`ClaudePass.swift`).
  The app then asks the server before each reply whether there's budget left, and says afterwards how many tokens it took
  (`CoachTime.swift`, `coach.go`). It's off because Claude answers "must have data retention enabled" to such a pass for Opus 5.6,
  though it's on. Anthropic knows of it (December 2026). See [Going straight to Claude](#going-straight-to-claude).
- **The phone works offline.** Each change is noted in the same save as the change itself, then sent. A new phone gets
  everything back except photos and files, which aren't backed up.
- **Backups are locked on the phone** (`Lock.swift`) with a key the server never gets. iCloud Keychain brings the key to someone's
  other devices, and Settings has it as a recovery code. See [Who can read what](#who-can-read-what).
- **Sign in with Apple is the only way in.** No passwords to leak or reset.
- **Before anything goes to Claude**, the app says what and asks. Apple requires that (5.1.2(i)).
- **It's serverless**: Google Cloud Run and a Neon database, both of which sleep when nobody's there. The first request
  after that waits for them to wake, which should be a second or two. Logging a meal or a workout never waits.
- **Nothing runs between requests.** Apple hears about a deleted account before the phone gets its answer. `nines chores`
  runs four times a day for the rest: trying again, checking plans that are about to lapse, and clearing out old rows.
- **The coach texts first, from the phone** (`Away.swift`). `nines look` runs twice an hour and wakes phones that are due with an
  empty push. The phone then has half a minute to look at how things stand, ask Claude and show a text. Never at night on their
  clock, at most three texts and eight looks a day, more only when they've talked since the last look. iOS hands these pushes over late or not at all (76 minutes late on a real phone on
  26 December), and never to an app that was swiped away. So each look, and closing the app, also leaves a text or two with iOS
  that show by themselves, unless a later look or a settled promise takes them back.
- **It isn't tied to Google.** The same container runs on any host, where it does its chores by itself
  and offers Prometheus metrics (`Backend/compose.yaml`).
- `Tests/Fixtures/contract.json` holds the app and server to the same shapes; both test suites read it.

## Money

One plan, by the month, so nobody is tied down.

| | A month |
|---|---|
| Price | $19.99 |
| Left after Apple's 30%, or its 15% (Small Business Program) | $13.99 or $16.99 |
| Most Claude can cost | $12.00 |

- So nobody can cost more than they pay, before tax and hosting.
- A trial costs at most about $2 per Apple Account, and deleting the account starts neither the trial nor the month again.
  The last reply can go slightly over a limit, since its cost is only known at the end.
- What a normal person uses isn't known yet. The admin page shows it. Check it before a big launch.

**Hosting** starts at about nothing and grows with use:

| | Price | For a small beta |
|---|---|---|
| Cloud Run | About 10¢ for each hour it's answering someone, with the first 50 hours a month free | $0 |
| Neon, free plan | 100 compute hours (400 hours awake at the smallest size) and 1 GB. Can go back 6 hours | $0 |
| Neon, Launch plan | 2.7¢ for each hour awake, 35¢ per GB a month. Can go back up to 7 days | $4 to $10, most of it for the coach texting first |
| The same, awake all month | The most it costs at the smallest size | $20 |

Move to the Launch plan before the first paying customer: six hours isn't enough to notice a mistake and undo it.
The small print (building, storing images, secrets, scheduling) should stay within Google's free amounts or cost cents.

Prices checked 2026-12-25: [Claude](https://platform.claude.com/docs/en/about-claude/pricing), [Cloud Run](https://cloud.google.com/run/pricing),
[Neon](https://neon.com/pricing), [Small Business Program](https://developer.apple.com/app-store/small-business-program/).

## Try it here

```
cp Backend/.env.example Backend/.env      # fill in MASTER_KEYS and a Claude key
cd Backend && docker compose up --build   # server :8080, Grafana :3000, Prometheus :9090
```

The admin page is on :8081. Then run the app in the simulator with `-server http://localhost:8080 -devlogin Sam`, and tap "Sign in for testing".

`Tools/server-test.sh` tests the server against a real Postgres. `Tools/test.sh` tests the app.

## Going live, once

1. **Apple developer site**
   - App ID `com.maruthgoyal.nines` (HealthKit, Sign in with Apple) and `com.maruthgoyal.nines.widgets`.
   - A key with Sign in with Apple and DeviceCheck: `APPLE_SIGNIN_KEY`, `APPLE_SIGNIN_KEY_ID`, `APPLE_TEAM_ID`.
   - For texting first: turn on Push Notifications for the app ID, and Apple Push Notifications service for that same key
     (Keys > the key > Edit). Then set `APPLE_PUSH_KEY_ID` to the key's ID in `env.yaml`. Without it, everything else works.
     Another key works too, as the secret `APPLE_PUSH_KEY`, which the deploy script then has to be told about.
   - Sign in with Apple's server-to-server address: `https://<domain>/webhooks/apple-account`.
2. **App Store Connect**
   - Paid Apps agreement, tax and bank details, then the Small Business Program.
   - A new app record. The name has to differ from the personal app's.
   - One subscription, `com.maruthgoyal.nines.monthly`.
   - An In-App Purchase key: `APPLE_STORE_KEY`, `APPLE_STORE_KEY_ID`, `APPLE_STORE_ISSUER_ID`.
   - Server notifications, version 2, for production and sandbox: `https://<domain>/webhooks/appstore`.
3. **Claude Console**: a workspace and key only for this, with a monthly spend limit.
4. **Neon**: a Postgres 18 project in AWS Oregon, growing to at most 1 CU. Copy the direct address, the one without
   `-pooler`: the server sets time limits that a pooled connection would pass on to others.
5. **Google Cloud**: a project with billing on. Fill in `Backend/cloudrun/env.yaml`, then run
   `Tools/deploy-server.sh setup`. It asks for the five secrets (for `DATABASE_URL`, the owner's address of the database) and does the rest, with a budget that emails at $25 a month.
   Google can't stop spending at a limit, so the server never runs on more than two machines. Both
   busy every second of the month would be about $140.
   Without a Google Workspace, the admin page's sign-in client has to be made once by hand; the script prints the link.
6. **A domain**, so the host can change without an app update. Cloud Run can map one for free, but Google calls that a
   preview and not ready for production. Its load balancer is, for about $18 a month. Starting with the first and moving
   later doesn't change the address. The load balancer needs another `CLIENT_IP_HEADER`; see the note in `env.yaml`.
7. Put the address in `Config/App.xcconfig` (`NINES_SERVER`) and `PUBLIC_URL`.
8. **A lawyer's look** at `/privacy` and `/terms`. They're honest drafts, not legal advice.
9. An outside uptime check at `/health`. It leaves the database asleep.

`MASTER_KEYS`: make it with `nines newkey` and keep a copy outside the host. It covers sign-in tokens and is a second lock on backups, so losing it still loses every backup.

## Free plans and codes

**Any time**, for you or a few friends: once they've signed in, open them on the admin page (under "Newest accounts") and press
"Give a free year". No code needed, and it works before launch. It costs up to `MONTHLY_BUDGET_USD` a month each.
"Set limit" on the same page gives one person another monthly limit, up to $1000. It holds for a free or paid plan, not for a trial.

Apple doesn't let an app unlock anything with codes of its own (3.1.1), so the codes are Apple's.

**After launch**, codes work from "Have a code?" on the plans screen, from a link, or in the App Store:

1. App Store Connect > the monthly plan > Offer codes. Make an offer that's free, for as long as you like, and choose that it doesn't renew.
   Then nobody is charged when it ends.
2. Add a custom code, like `NINESFRIENDS`, with as many uses as you have friends. Each person can use it once.
3. Send them the link that App Store Connect shows. It installs the app too.

The same page makes codes for money off instead. Codes only work once the app is for sale, and can take an hour to start.

**Before launch**, friends come in through TestFlight and need no code. Set `FRIENDS_UNTIL` in `Backend/cloudrun/env.yaml` to a
day, like `"2027-03-31"`, and deploy. Then everyone who signs in has the whole plan for free until that day, without picking one.
Without it they get the free trial, and a test purchase adds nothing to it.

**Empty `FRIENDS_UNTIL` and deploy before the app goes on sale.** Until then nobody would ever need to pay.

- Each friend can cost up to `MONTHLY_BUDGET_USD` a month in Claude, and nothing comes back. That goes for both ways.
- While `FRIENDS_UNTIL` is on, App Store reviewers get a full plan too. So keep the TestFlight link to friends, with a limit on how many can join.
- Friends outside your App Store Connect team are external testers, so Apple looks at the first build before they get it.
  The texts for that are in [FRIENDS.md](FRIENDS.md).

## App Store review

- `Tools/release.sh` sends the branch that's checked out. Give this version its own repository before others work on it.
- App Privacy answers match `App/Resources/PrivacyInfo.xcprivacy`: email, user ID, health, fitness, photos, other
  content and purchases, linked to the person; crash data, not linked. No tracking.
- Reviewers use the sandbox. A sandbox purchase gives trial-sized coach time unless `FRIENDS_UNTIL` is set, so it can't be used to run up a bill.
- In the review notes, say the coach is an AI, where the consent screen is, and that the demo needs no account.
- Already in the app: account deletion, restore purchases, terms and privacy on the plans screen, and a reminder to see a doctor.

## Running it

| What | How |
|---|---|
| Deploy | `Tools/deploy-server.sh`. The database is updated first. The new version is tried at an address of its own, and only then gets new requests while the old one finishes its replies. For three minutes after that, an error or a failed check switches back by itself |
| Undo | `Tools/deploy-server.sh back`, a few seconds. Database changes only ever add, and a test checks that, so the version before keeps working |
| Change a secret | `gcloud secrets versions add <NAME> --data-file -`, then deploy |
| Change the master key | Put the new one first: `MASTER_KEYS=2:new,1:old`. Keep the old one: older backups still need it |
| Stop spending | Lower the limit in the Claude Console. The app then says the coach is out for a moment, and logging still works |
| New passwords for the database | Every Monday by itself (`nines rotate`). At once: `gcloud run jobs execute nines-rotate --region us-west1 --wait`, twice to shut out both logins of a service. If it says that the owner's password is wrong, reset it in Neon and save the new address as `DATABASE_URL` |
| Restore the database | Restore to a new one, save its owner's address as a new version of `DATABASE_URL`, then run `nines-migrate` and `nines-rotate` and deploy. Phones notice that it's behind and send everything again |
| Look at who's misusing it | The admin page: `gcloud run services describe nines-admin --region us-west1 --format 'value(status.url)'` |
| Practise a restore | Before launch, then every few months |

On Cloud Run, two alerts go out by email. One says the server can't be reached: Google checks it from several places every
five minutes, and replaces a machine that hangs. The other covers everything the server logs as an error: failing requests, Claude refusing the key, usage
that wasn't saved, Apple not hearing about a deletion for a day, and an app version that crashes a lot. Google's own
Cloud Run page has requests, speed and errors. On an ordinary host, `Backend/ops` has eleven alerts and a dashboard.

When Google stops a machine in the middle of a reply, it gives it ten seconds. What the reply cost is still counted, and
the person has to ask again. That should be rare: a new version lets running replies finish.

## Bad actors

**The admin page** is a second service, `nines-admin`. It isn't on the public address, and Google's login (Identity-Aware
Proxy) lets in only the people you name. It works on a phone. It shows:

- What Claude cost today and this month, free trials against their daily limit, paying people, refunds and crashes.
- Accounts worth a look, and why. Everything that was done, and by whom.
- One person's plan, daily cost, phones and odd events. Find them by email, account ID, Apple's subscription ID, or the ID
  Anthropic would name if it ever reports someone. **It never shows what people log or say.** The server has only the locked backup, and no chats.

**What gets someone on the list**

| Sign | From |
|---|---|
| Requests the app never makes, or made-up receipts | 5 in 30 days |
| Replies that Claude's safety checks stopped | 5 in 30 days |
| Using a subscription that belongs to another account | 3 in 30 days |
| Refunds from Apple | 2 in a year |
| Phones used on one account | 6 in a week |
| New accounts from the same network | 4 in a week |

These are first guesses, in `abuse.go`. All of them have innocent causes, so nobody is closed automatically. You get
one alert per person until you've looked, checked four times a day.

**What you can do**: close an account with a reason, open it again, sign out every phone, or mark it as fine. Closing stops
the coach and the backup at once. They can still sign in, take their data and delete the account, which Apple and privacy
law expect. Deleting and signing up again with the same Apple Account stays closed for a year. Only they can cancel
the plan with Apple, and the app tells them to.

**What caps the damage meanwhile**: each trial is $2, each plan $12 a month. The last reply can go past that: nobody
knows what one costs until it's written. Usually that's cents, and at worst, with a document as long as Claude can read, up to
about $9. So before each reply, the most it could cost is set aside, and others wait until there's room for them. All free trials together stop at
`TRIAL_DAILY_USD` ($5) a day until midnight UTC. That one raises an alert too. `"0"` stops all trials.

Claude itself stops for everyone, the personal app too, at the spend limit set in the Claude Console: $50 a month since 25 December
2026. The app then says when the coach is back and keeps the message, and the server raises an alert. Raise that limit and
`TRIAL_DAILY_USD` before a big launch.

**What costs the most** is Claude loading a long chat again once five minutes have passed. So in a workout the app has Claude read the chat again
every four minutes or so, without an answer (`CoachEngine.keepLoaded`), which costs a 25th of loading it. Those requests say `only_loads` in the log.
After its first message, the coach also hears only what changed in the app (`Snapshot.changes`). On the numbers of 26 December 2026 an hour-long cache would
have saved half as much, because every load costs 60% more.
After a longer break, a chat of more than 85,000 tokens starts a fresh thread with what's saved about the person and the last 60 messages.

**One trial per phone**: Apple remembers that a phone has had its trial, through DeviceCheck, even if the app is deleted or the
phone erased. Another Apple Account on it needs a plan right away. If Apple can't be asked, the person gets a trial and the
server logs an error. Someone who buys a used phone can be caught by this, so expect the odd email to support.
Turn it off with `ONE_TRIAL_PER_PHONE: ""`. It only works in builds from TestFlight or the App Store.

**What gets past it**: a closed person can come back with another Apple Account, but only by paying, or with another phone.

## The coach's voice

`POST /v1/voice` passes one line to `Voice/serve.py`, an open speech model on the Mac mini, and streams the sound back. It costs
nothing per line, so it doesn't count towards anyone's month; each person gets 60 lines a minute. The phone keeps each line it has
heard, and falls back to its own voice with no signal or no first sound within a second and a half. So with the mini off or busy, people
hear the iPhone's voice and nothing breaks.

`VOICE_URL` in `env.yaml` says where the voice is. Empty, the server answers 204 and every phone uses its own voice. The mini only
answers our server: each request carries a token that Google signs for the server's own account, so there's no key to keep. It writes
down neither the lines nor the sound.

## Who can read what

Nobody but the person can open what's in their backup. Chats pass through the server in the open, because Claude has to read them,
and aren't kept. So say "we don't store your chats", never "we can't read them", until chats go straight to Claude.

| Who | What |
|---|---|
| Us, with the database, the keys, the logs and the admin page | Emails, plans, tokens used and when, how big a backup is and when it changed. Not what's in it, not even which kinds of things |
| Us, if we changed the server to do it | Chats as they pass through |
| Neon and Google | The same or less. Google runs the machine that chats pass through |
| Apple | Payments, and when a phone was woken. The backup key passes through iCloud Keychain, which Apple can't open |
| Anthropic | What people send their coach, normally deleted within 30 days. The Claude Console shows us costs, not the words |

What people still trust us with: that a later version of the server or the app keeps doing this. Someone who loses every device and the
recovery code loses the backup, and nobody can help. Turn on two-step login for Google, Neon, Apple, GitHub and the Claude Console.

- Backups from before the lock (25 December 2026) can be opened with `MASTER_KEYS`. The app sends everything again, locked, as new rows. The old rows stay until someone clears them by hand.
- The server and the admin page run as different Google accounts. Only the server's can reach the keys.
- Each signs in to the database with a login of its own (`grants.sql`). The server's can change what's in the tables but not the tables themselves. The admin page's
  can't see backups, keys, Apple IDs or sign-in tokens. Only the two jobs that update the database and change passwords are its owner.
- An account's key only opens for its own Apple ID, and a sign-in only works for the account it was made for. So changing either in the database opens nobody's backup.
- Those passwords change every Monday. Each service has two logins and moves to the other one, so nothing is cut off.
- The database has to prove its name before the server sends it anything, even if its address only says `sslmode=require`.
- Each account's backup stops at 50 MB and all crash reports together at 20 MB. The chores raise an alert when the database passes `DATABASE_ALERT_MB`.
- Big requests wait their turn, so a few people can't fill the server's memory.
- A separate review on 2026-12-25 found five holes that mattered, all fixed. What it found that still stands is under [Not in it yet](#not-in-it-yet).

## Going straight to Claude

Do this once Claude takes Opus 5.6 from App Attest. No new version of the app is needed for the switch itself.

1. On the mini, a Mac with macOS 27 that's registered as a device in the Apple account: `Tools/direct.sh` has to pass, then
   `Tools/direct.sh chat`. A simulator can't try it, since it can't prove to Apple that it's a real phone.
2. Set `COACH_DIRECT: "1"` in `env.yaml`. In the same deploy, change `privacy.html` and its date to say that chats don't pass through us.
   Phones follow when they next ask for their account. The words in the app (`SignInView.swift`) can change with its next version.
3. Only say "we can't read your chats" once the way through the server is out of the app and `/v1/messages` is gone.
4. A hacked phone could then report too little use. The spend limit in the Claude Console caps that.

## Not in it yet

- Paying on the web. It was built with Stripe and taken out again; commit `34b81f6` still has it.
- Photos in the backup.
- Checking the signature on Google's login to the admin page.
- Protection from a flood sent from many addresses at once. One address or account can't keep others waiting for long, but many together could. They'd reach nothing.
- Limits on rapid tries that hold across machines. Each counts its own, and at most two run.
- Two phones used at the same moment: the last change wins.
