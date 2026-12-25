#!/bin/bash
# Asks each of the app's models for one word straight from this Mac, with a real pass from Apple and Anthropic. Costs less than a cent.
# Needs macOS 27, someone logged in, and this Mac registered as a device in the Apple account.
#   Tools/direct.sh             check
#   Tools/direct.sh chat [model]   a made-up chat with the whole prompt and every tool, and a look at whether to text first. About 50 cents.
#                               Wants the file that testTheServerAcceptsWhatTheCoachSends writes with TEST_RUNNER_REQUESTS=<here>/build/direct/requests
#   Tools/direct.sh register    also let Xcode register this Mac and make its profile. Once
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
stop() { echo "$1" >&2; exit 1; }
one() { sed -nE "s/^ *static let $1 = \"([^\"]+)\".*/\1/p" App/Coach/ClaudeClient.swift; }

auth=()
if [ "${1:-}" = register ]; then
  key=$(ls ~/.appstoreconnect/private_keys/AuthKey_*.p8) && [ "$(wc -l <<< "$key")" -eq 1 ] || stop "Keep one key in ~/.appstoreconnect/private_keys."
  issuer=$(sed -nE 's/^ *ASC_ISSUER_ID *= *([0-9a-fA-F-]{36}).*/\1/p' Config/Local.xcconfig)
  id=${key##*/AuthKey_}
  auth=(-allowProvisioningUpdates -allowProvisioningDeviceRegistration -authenticationKeyPath "$key" -authenticationKeyID "${id%.p8}" -authenticationKeyIssuerID "$issuer")
fi

out=$PWD/build/direct
mkdir -p "$out"
xcodegen generate --quiet --spec Tools/direct/project.yml
xcodebuild build -project Tools/direct/Direct.xcodeproj -scheme Direct -configuration Release -destination 'platform=macOS' \
  -derivedDataPath "$out/made" ${auth[@]+"${auth[@]}"} > "$out/build.log" 2>&1 || { tail -40 "$out/build.log"; exit 1; }

: > "$out/said"
asked=("$(one model)" "$(one spare)") input=/dev/null
if [ "${1:-}" = chat ]; then
  input=$out/requests; asked=(chat "${2:-$(one model)}")
  [ -s "$input" ] || stop "Write the chat first, see above."
fi
open -W -n --stdin "$input" --stdout "$out/said" --stderr "$out/errors" --env VERSION="$(one version)" --env BETAS="$(one betas)" \
  "$out/made/Build/Products/Release/Direct.app" --args "${asked[@]}"
cat "$out/said"
grep -qx 'Every model answered.' "$out/said"
