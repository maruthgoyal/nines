#!/bin/bash
# Signs the app and sends it to TestFlight, once its tests have passed. Uses only what's committed on GitHub's main.
#   Tools/release.sh            sign and send. Runs every test alongside if none have passed here on this code
#   Tools/release.sh check      sign without testing or sending, to check the Apple setup
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
stop() { echo "$1" >&2; exit 1; }

mode=${1:-send}
case "$mode" in send | check) ;; *) stop "Use Tools/release.sh, or Tools/release.sh check." ;; esac
team=$(sed -nE 's/^ *DEVELOPMENT_TEAM *= *([A-Z0-9]{10}).*/\1/p' Config/Local.xcconfig 2> /dev/null || true)
[ -n "$team" ] || stop "Config/Local.xcconfig needs a line DEVELOPMENT_TEAM = your 10-character team ID. See docs/RELEASING.md."

# With an App Store Connect key, nothing here needs the screen, a password or the account in Xcode.
# Without one, Xcode's account is used. See docs/RELEASING.md.
auth=()
shopt -s nullglob
keys=(~/.appstoreconnect/private_keys/AuthKey_*.p8)
if [ ${#keys[@]} -gt 0 ]; then
  [ ${#keys[@]} = 1 ] || stop "There's more than one key in ~/.appstoreconnect/private_keys. Keep only the one for releases."
  key=${keys[0]}
  issuer=$(sed -nE 's/^ *ASC_ISSUER_ID *= *([0-9a-fA-F-]{36}).*/\1/p' Config/Local.xcconfig)
  [ -n "$issuer" ] || stop "Config/Local.xcconfig needs a line ASC_ISSUER_ID = the issuer ID shown above the keys in App Store Connect."
  [ -z "$(find "$key" -perm +077)" ] || stop "Other users can read $key. Run: chmod 600 $key"
  id=${key##*/AuthKey_}
  auth=(-authenticationKeyPath "$key" -authenticationKeyID "${id%.p8}" -authenticationKeyIssuerID "$issuer")
fi

if [ "$mode" = send ]; then
  [ -z "$(git status --porcelain)" ] || stop "There are changes here that aren't committed."
  git fetch --quiet origin main
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || stop "This isn't the newest version on GitHub's main."
  # Whoever tests picks the tap-through tests the change touches. These tools and the docs can change without testing again.
  passed=
  while read -r commit what; do
    if git diff --quiet "$commit" HEAD -- . ':!Tools' ':!docs' 2> /dev/null; then
      passed=1
      echo "Passed at ${commit:0:7}: ${what:-every test}."
    fi
  done < <(cat build/tested 2> /dev/null)
fi

# The date and time, so it always goes up.
build="$(date -u +%Y%m%d).$((10#$(date -u +%H%M)))"
out=build/release
rm -rf "$out"
mkdir -p "$out"
xcodegen generate --quiet

testing=
if [ "$mode" = send ] && [ -z "$passed" ]; then
  # In a process group of its own, so stopping early stops everything it started.
  set -m; GENERATED=1 Tools/test.sh & testing=$!; set +m
  trap '[ -z "$testing" ] || kill -- "-$testing" 2> /dev/null || true' EXIT
fi

echo "Building $build for iPhone."
# Signing only at export means no development certificate is needed. Apple keeps the distribution certificate.
xcodebuild archive -project Coach.xcodeproj -scheme Coach -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$out/Coach.xcarchive" \
  CURRENT_PROJECT_VERSION="$build" CODE_SIGNING_ALLOWED=NO > "$out/archive.log" 2>&1 || { tail -60 "$out/archive.log"; exit 1; }

# Export reads the entitlements from the existing signature, so give it one.
app="$out/Coach.xcarchive/Products/Applications/Coach.app"
for extension in "$app"/PlugIns/*.appex; do codesign --force --sign - "$extension"; done
codesign --force --sign - --entitlements Config/Coach.entitlements "$app"

echo "Signing."
cp Config/ExportOptions.plist "$out/export.plist"
plutil -insert teamID -string "$team" "$out/export.plist"
export_app() {
  xcodebuild -exportArchive -archivePath "$out/Coach.xcarchive" -exportPath "$out/$1" \
    -exportOptionsPlist "$out/export.plist" -allowProvisioningUpdates ${auth[@]+"${auth[@]}"} > "$out/$1.log" 2>&1 || { tail -60 "$out/$1.log"; exit 1; }
}
export_app ipa
unzip -q "$out"/ipa/*.ipa -d "$out/unpacked"
codesign -d --entitlements - --xml "$out/unpacked/Payload/Coach.app" 2> /dev/null | plutil -convert xml1 -o "$out/entitlements.plist" -
grep -q com.apple.developer.healthkit "$out/entitlements.plist" || stop "The signed app has lost its Apple Health entitlement."
[ "$(plutil -extract aps-environment raw "$out/entitlements.plist" 2> /dev/null || true)" = production ] || stop "The signed app can't get push notifications. Turn on Push Notifications for the app ID at developer.apple.com and try again."
[ "$mode" = send ] || { echo "Signed. Nothing was sent."; exit 0; }

if [ -n "$testing" ]; then
  wait "$testing" || { testing=; stop "The tests failed, so nothing was sent."; }
  testing=
fi

echo "Sending."
plutil -replace destination -string upload "$out/export.plist"
export_app upload
git tag "testflight-$build"
git push --quiet origin "testflight-$build" || echo "The tag testflight-$build is only on this Mac."
echo "Sent $build to TestFlight. Apple usually takes a few minutes to process it."
