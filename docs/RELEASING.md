# Tests and TestFlight

Everything runs on the Mac mini, with Apple's own tools and XcodeGen. GitHub only keeps the code.

| Command | What it does |
|---|---|
| `Tools/test.sh logic` | The logic tests |
| `Tools/test.sh testEndEarly` | The logic tests and the one tap-through test you name |
| `Tools/test.sh` | Every test |
| `Tools/release.sh check` | A signed build that isn't sent, to check the Apple setup |
| `Tools/release.sh` | Every test, unless they already passed here on this code, then a signed build goes to TestFlight |
| `Tools/release.sh tested` | A signed build goes to TestFlight without testing here, for when the tests that matter for the change have already passed |

Each run makes its own simulator, with this Mac's newest iOS, and deletes it afterwards.
A release is only made from the newest commit on GitHub, on the branch that's checked out, with nothing uncommitted, and a failed
test stops it. With `tested`, that's up to whoever runs it. The build number is the date and time in UTC, so it always goes up, and each version sent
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

- Builds are marked for internal testing only. Remove `testFlightInternalTestingOnly` from
  `Config/ExportOptions.plist` before inviting outside testers or going to the App Store.
- TestFlight builds stop opening after 90 days, so send a fresh one before then.
- A new capability has to be added in `project.yml` and also turned on for the app ID at Apple.
