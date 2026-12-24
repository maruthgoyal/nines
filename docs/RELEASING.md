# Builds and TestFlight

Everything runs on GitHub's Macs. No cable and no Mac of your own.

| When | What runs |
|---|---|
| A pull request is opened or updated | Logic tests |
| A pull request has the label `all-tests` | Logic tests and tap-through tests |
| The label `check-signing` is added to a pull request | A signed build that is not uploaded, to check the Apple setup |
| Something lands on `main` (other than docs) | All tests, then a signed build goes to TestFlight |
| Started by hand, Actions > TestFlight > Run workflow | The same, on demand |
| Started by hand, Actions > Tests > Run workflow | Logic tests, plus all the tap-through tests or just the one you name |

A failed test stops the upload. The build number is the GitHub run number, so it always goes up.
Raise `MARKETING_VERSION` in `project.yml` for a new version.

## Setup, once

1. A paid Apple Developer Program membership.
2. The app ID and its widget's ID registered with Apple, with HealthKit turned on for the app,
   and an app record in App Store Connect that uses the app ID.
3. An App Store Connect **team** API key with the Admin role. Apple refuses to sign with lesser roles.
4. These secrets in the repository, under Settings > Secrets and variables > Actions:

| Secret | Value |
|---|---|
| `ASC_KEY_ID` | The key's ID |
| `ASC_ISSUER_ID` | The issuer ID shown above the keys |
| `ASC_KEY_P8` | The full text of the downloaded `.p8` file |
| `APPLE_TEAM_ID` | The 10-character team ID from the membership page |

5. In App Store Connect > TestFlight, an internal testing group with automatic distribution on.

An Anthropic key is never needed here. The tests use the scripted coach, and the app keeps its key on the phone.

## Good to know

- Builds are marked for internal testing only. Remove `testFlightInternalTestingOnly` from
  `Config/ci/ExportOptions.plist` before inviting outside testers or going to the App Store.
- The archive is built unsigned and signed at export. Signing earlier would make a new
  development certificate on every run until Apple's limit is hit.
- TestFlight builds stop opening after 90 days, so run a fresh one before then.
- A new capability has to be added in `project.yml` and also turned on for the app ID at Apple.
