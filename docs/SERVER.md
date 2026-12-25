# The server on your Mac

A small program for the coach app. It uses only Swift and Apple's own frameworks, and does three things:

1. **Keeps Claude's credentials**, so the app never needs a key.
2. **Texts first.** The phone sends it how things stand. It looks in at good moments, with the app closed, and texts through Apple when there's a reason.
3. **Hands the phone short-lived tokens**, so the app can ask Claude directly and keeps working while the Mac can't be reached.

The coach you chat with, workouts, timers and logging run on the phone, and work without the Mac.

The app asks `https://your-mac.your-tailnet.ts.net`. Tailscale receives that and passes it to the server on `127.0.0.1:8377`.

| Command, on the Mac | What it does |
|---|---|
| `Tools/server.sh install` | Builds it, asks for the Claude key, starts it at login and shares it on the tailnet. Run it again to update: it won't ask again |
| `Tools/server.sh status` | Whether it's running and reachable, and what's set up |
| `Tools/server.sh set-push FILE.p8` | Lets it text you with the app closed |
| `Tools/server.sh set-tokens` | Uses short-lived tokens instead of a key |
| `Tools/server.sh set-key` | Changes the key |
| `Tools/server.sh rehearse` | Shows what the coach would text you right now. Costs one request, sends nothing |
| `Tools/server.sh test-push` | Sends a test text to your phone |
| `Tools/server.sh uninstall` | Removes all of it, with everything it kept |

## Setup, once

1. Tailscale on the Mac and the phone, signed in as the same person, with MagicDNS and HTTPS certificates turned on in its admin console.
   Turning on HTTPS puts the Mac's Tailscale name in a public list of certificates.
2. A new key in the Claude Console, in a workspace of its own with a monthly spend limit.
3. `Tools/server.sh install` in Terminal on the Mac.
4. The Mac's name in the app, under Settings > Coach on your Mac. Or put `COACH_SERVER = your-mac.your-tailnet.ts.net` in
   `Config/Local.xcconfig`, and every copy of the app built there knows it from the start.

**To be texted first:** at developer.apple.com > Certificates, Identifiers & Profiles > Keys, make a key with Apple Push Notifications service,
for Production and the app's ID only. Apple offers the download once. Then `Tools/server.sh set-push ~/Downloads/AuthKey_XXXXXXXXXX.p8`.
Copies installed from Xcode use Apple's test service, which needs a Sandbox key.

**For short-lived tokens:** `Tools/server.sh set-tokens` prints what to enter in the Claude Console and asks for two IDs back. It needs the admin role there.

## Texting first

- The phone sends its state a few seconds after something changes, when the app is put away, and when the server asks with a silent push. iOS decides
  whether a silent push gets through, so what the server knows can be older. It tells the coach how old.
- The coach picks when to look next. The server keeps it to 6 looks and 3 texts a day, 90 minutes between texts, from 7:00 to 22:00 on the phone's clock,
  and never while the app is in use or a workout is running. After two days without the app it looks once a day, after two weeks not at all.
- It can't change the plan. It can leave a note, which the coach in the app gets when it opens.
- Each look is one Claude request. The log has its token counts.
- Settings > Texts you first turns it off.

## Short-lived tokens

This is Anthropic's Workload Identity Federation. The Mac signs a note with a key in its Secure Enclave, and Anthropic answers with a token
that can only ask Claude, in one workspace, for at most 24 hours. The phone gets a new one whenever it reaches the Mac. There's no key to copy or leak.
A token works for whoever has it until it runs out. If the phone is lost, archive the rule in the Console.

## When it can't be used

With a token, the app asks Claude directly. Without one, it asks the server whether it's ready before each request, for at most 4 seconds. If it isn't,
the app uses the key on the phone, if there is one, and leaves the server alone for a minute.

It starts when someone logs in to the Mac, so after a power cut it stays off until then. While it runs, the Mac doesn't go to sleep by itself.

## Who can use it, and what it keeps

- It listens on `127.0.0.1` only. No other device can reach it except through Tailscale.
- It answers only the Tailscale sign-in that the Mac itself uses, as reported by Tailscale, and only under the Mac's own Tailscale name.
  It refuses anything that comes through Tailscale Funnel.
- Of Anthropic's API it passes on `POST /v1/messages` and nothing else. Those messages are never saved.
- For texting first it keeps the latest state from the phone: goals, what the coach remembers, promises, two weeks of results, meals and the last 30 chat messages.
  No photos or files. Erasing the app's data, or Stop using in Settings, erases it here too if the Mac can be reached.
- Everything it keeps, keys included, is in `~/Library/Application Support/Nines Server/Kept`, encrypted with a key that can't leave this Mac's Secure Enclave.
- What a notification says goes through Apple, who could read it. Notes for the app don't.
- The log has statuses, times and token counts, never what's said:
  `log show --last 1h --predicate 'subsystem == "com.maruthgoyal.nines-server"'`
- A program that already runs on the Mac under your account could use it. The spend limit is there for that.
