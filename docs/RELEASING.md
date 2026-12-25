# Tests and TestFlight

Everything runs on the Mac mini, with Apple's own tools and XcodeGen. GitHub only keeps the code.

| Command | What it does |
|---|---|
| `Tools/test.sh` | Every test |
| `Tools/test.sh testEndEarly testSettings` | The logic tests and the tap-through tests you name |
| `Tools/test.sh logic` | The logic tests |
| `Tools/release.sh` | A signed build goes to TestFlight. If no tests have passed here on this code, every test runs while it builds, and a failure stops it |
| `Tools/release.sh mine` | The same for the owner's phone, with a way through our server if Claude turns the phone away. Never for anyone else |
| `Tools/release.sh check` | A signed build that isn't sent, to check the Apple setup |

The tests run on up to six simulators, from "Nines 1" to "Nines 7", with this Mac's newest iOS. They stay on between runs,
every checkout uses the same ones, and the app is removed from them before each run. Each takes the next batch of tests when
it's free, and a simulator that comes free later joins in. A run that has none gets one from a run that has several, after
that one's current batch. The app is built meanwhile. Up to five failures get one more go, alone, on a new simulator, and
the run says which passed the second time. Skipped tests are named, and only the two that make pictures may skip themselves.
`Tools/test.sh` notes in `build/tested` what passed on which commit. For a release, the logic tests and the tap-through
tests its changes touch are enough.
A release is only made from the newest commit on GitHub, on the branch that's checked out, with nothing uncommitted. The build number is the date and time in UTC, so it always goes up, and each version sent
is tagged `testflight-<build>`. Raise `MARKETING_VERSION` in `project.yml` for a new version.

## Setup, once

1. A paid Apple Developer Program membership.
2. The app ID and its widget's ID registered with Apple, with HealthKit turned on for the app,
   and an app record in App Store Connect that uses the app ID.
3. On the Mac: Xcode 27.2 or a later 27 with its iOS simulator, and XcodeGen.
4. An App Store Connect key, so releases never need the screen or a password: in App Store Connect >
   Users and Access > Integrations > App Store Connect API, make a team key with the Admin role (signing
   fails with less) and download it. Apple offers the download once. Move it to
   `~/.appstoreconnect/private_keys/`, keep its name `AuthKey_<key ID>.p8`, and run `chmod 600` on it.
   Never put it in the repo. If the Mac is lost, revoke the key on the same page.
   Without a key, the account in Xcode > Settings > Apple Accounts is used. That needs an unlocked
   screen the first time, and asks to sign in again now and then.
5. `Config/Local.xcconfig`, which git ignores, with the line `DEVELOPMENT_TEAM = ` and the 10-character team ID,
   and with a key also `ASC_ISSUER_ID = ` and the issuer ID shown above the keys.
6. In App Store Connect > TestFlight, an internal testing group with automatic distribution on.

An Anthropic key is never needed here. The tests use the scripted coach, and the app keeps its key on the phone.

## Good to know

- A build only reaches the internal group by itself. Outside testers get one after Apple's look at it and only if
  someone adds it to their group. What to fill in is in `docs/FRIENDS.md`.
- TestFlight builds stop opening after 90 days, so send a fresh one before then.
- A new capability has to be added in `project.yml` and also turned on for the app ID at Apple.
