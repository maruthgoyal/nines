# Letting friends in

Everything App Store Connect asks for before people outside the team can test. Maruth
shares the link.

## Test information

**Beta app description**

> Nines is a coach in your pocket for workouts, food and habits. Tell it what you want and what your weeks look like, and it
> makes a plan, texts you like a person would, and changes the plan when life does. What counts is showing up for the things you
> control, not the number on the scale.

**What to test**

> Set up with the coach, then use it for a few days like you mean it: do a workout, log a meal with a photo, tell it when a day
> goes wrong. Pick the plan if you run out of trial. Apple charges nothing in TestFlight.
> Tell me where it was confusing, slow or wrong. A screenshot in TestFlight reaches me directly.

**Feedback email:** maruthgoyal+nines@gmail.com

**Privacy policy:** https://nines-909153507227.us-west1.run.app/privacy

## Beta review

**Sign-in required:** no. The reviewer can use the demo without an account, or their own Apple Account.

**Review notes**

> The coach is an AI, Claude, made by Anthropic. Before anything is sent to it, the app shows what is sent and to whom, and asks.
> Chats pass through our server on the way to Anthropic, which answers them. The server doesn't store or log them. Backups are
> locked on the phone, with a key we don't have.
> To look around without an account, tap "Look around with a demo coach" on the first screen.
> To try the coach, use Sign in with Apple. A free trial starts by itself. Subscriptions run in Apple's sandbox.
> Deleting the account: Settings > Delete account.
> Apple Health, calendar, camera, microphone and notifications are optional and only asked for when first used.
> Nines gives general fitness and food guidance, not medical advice, and says so in the app.

**Contact:** Maruth Goyal, maruthgoyal+nines@gmail.com, and a phone number that Maruth types in there.

**Export compliance:** only standard encryption, exempt.

## On the day

1. `COACH_DIRECT` stays out of `Backend/cloudrun/env.yaml`, so chats go through the server with the newest model.
2. Set `FRIENDS_UNTIL` in the mini's `Backend/cloudrun/env.yaml` and deploy, so a plan picked in TestFlight is a full one.
3. The Claude Console has a spend limit of $50 a month for everyone together. Each friend can cost up to `MONTHLY_BUDGET_USD`.
4. TestFlight > external group "Friends" > add the build > submit it for beta review.
5. Once approved, turn on the group's public link, for 10 people at most. Whoever has the link can join and gets a full plan,
   so it's for friends only. Turn it off once everyone is in.
