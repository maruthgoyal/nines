# The server that keeps the Claude key

A small program on your Mac adds the Claude key to the coach's requests, so the key is typed once, there, and never into the app.
The coach still runs on the phone, and so do workouts, timers and logging. It uses only Swift and Apple's own frameworks.

The app asks `https://your-mac.your-tailnet.ts.net`. Tailscale receives that and passes it to the server on `127.0.0.1:8377`, which passes it to Claude.

| Command, on the Mac | What it does |
|---|---|
| `Tools/server.sh install` | Builds it, asks for the key, starts it at login and shares it on the tailnet. Run it again to update |
| `Tools/server.sh status` | Whether it's running and reachable |
| `Tools/server.sh set-key` | Changes the key |
| `Tools/server.sh uninstall` | Removes all of it, the key too |

## Setup, once

1. Tailscale on the Mac and the phone, signed in as the same person, with MagicDNS and HTTPS certificates turned on in its admin console.
   Turning on HTTPS puts the Mac's Tailscale name in a public list of certificates.
2. A new key in the Claude Console, in a workspace of its own with a monthly spend limit.
3. `Tools/server.sh install` in Terminal on the Mac.
4. The Mac's name in the app, under Settings > Coach on your Mac. Or put `COACH_SERVER = your-mac.your-tailnet.ts.net` in
   `Config/Local.xcconfig`, and every copy of the app built there knows it from the start.

## When it can't be used

The app asks the server whether it's ready before each request, for at most 4 seconds. If it isn't, the app uses the key on the phone, if there is one,
and leaves the server alone for a minute. Settings shows how often it answered.

It starts when someone logs in to the Mac, so after a power cut it stays off until then.

## Who can use it

- It listens on `127.0.0.1` only. No other device can reach it except through Tailscale.
- It answers only the Tailscale sign-in that the Mac itself uses, as reported by Tailscale, and only under the Mac's own Tailscale name.
  It refuses anything that comes through Tailscale Funnel.
- It passes on `POST /v1/messages` and nothing else of Anthropic's API.
- The key is in the Mac's login keychain. Messages are never saved. The log has the status and how long each request took:
  `log show --last 1h --predicate 'subsystem == "com.maruthgoyal.nines-server"'`
- A program that already runs on the Mac under your account could use it. The spend limit is there for that.
