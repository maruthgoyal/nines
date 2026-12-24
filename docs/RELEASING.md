# Tests and TestFlight

Everything runs on the Mac mini, with Apple's own tools and XcodeGen. GitHub only keeps the code.

| Command | What it does |
|---|---|
| `Tools/test.sh logic` | The logic tests |
| `Tools/test.sh testEndEarly` | The logic tests and the one tap-through test you name |
| `Tools/test.sh` | Every test |
| `Tools/release.sh check` | A signed build that isn't sent, to check the Apple setup |
| `Tools/release.sh` | Every test, unless they already passed here on this code, then a signed build goes to TestFlight |

Each run makes its own simulator, with this Mac's newest iOS, and deletes it afterwards.
A release is only made from the newest commit on GitHub's `main`, with nothing uncommitted, and a failed
test stops it. The build number is the date and time in UTC, so it always goes up, and each version sent
is tagged `testflight-<build>`. Raise `MARKETING_VERSION` in `project.yml` for a new version.

## Setup, once

1. A paid Apple Developer Program membership.
2. The app ID and its widget's ID registered with Apple, with HealthKit turned on for the app,
   and an app record in App Store Connect that uses the app ID.
3. On the Mac: Xcode 27.2 or a later 27 with its iOS simulator, and XcodeGen.
4. In Xcode > Settings > Apple Accounts, signed in with the account that has the membership. Xcode uses it
   to sign and to send. It asks to sign in again now and then.
5. `Config/Local.xcconfig`, which git ignores, with the line `DEVELOPMENT_TEAM = ` and the 10-character team ID.
6. In App Store Connect > TestFlight, an internal testing group with automatic distribution on.

An Anthropic key is never needed here. The tests use the scripted coach, and the app keeps its key on the phone.

## Good to know

- Builds are marked for internal testing only. Remove `testFlightInternalTestingOnly` from
  `Config/ExportOptions.plist` before inviting outside testers or going to the App Store.
- TestFlight builds stop opening after 90 days, so send a fresh one before then.
- A new capability has to be added in `project.yml` and also turned on for the app ID at Apple.
