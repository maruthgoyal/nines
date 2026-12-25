#!/bin/bash
# Runs the tests on a simulator made for this run, so nothing an earlier run allowed or saved can hide a problem.
#   Tools/test.sh                  every test
#   Tools/test.sh logic            just the logic tests
#   Tools/test.sh testA testB      the logic tests and the tap-through tests you name
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
# What this run tests, if it's all committed.
tested=$([ -n "$(git status --porcelain)" ] || git rev-parse HEAD)

xcodegen generate --quiet
mkdir -p build
rm -rf build/logic.xcresult build/taps.xcresult

id=$(xcrun simctl create "Nines tests $$" "iPhone 18 Pro")
trap 'xcrun simctl shutdown "$id" 2> /dev/null || true; xcrun simctl delete "$id"' EXIT
run=(-project Coach.xcodeproj -scheme Coach -destination "platform=iOS Simulator,id=$id" -derivedDataPath build/dd)

# Starts it while the app builds. Alerts need a simulator that has been up for a while.
Tools/start-simulator.sh "$id" & starting=$!
echo "Building."
xcodebuild build-for-testing "${run[@]}" > build/build.log 2>&1 || { tail -60 build/build.log; kill "$starting" 2> /dev/null || true; exit 1; }
wait "$starting"

check() {
  local name=$1; shift
  echo "Running the $name tests."
  xcodebuild test-without-building "${run[@]}" -parallel-testing-enabled NO -resultBundlePath "build/$name.xcresult" "$@" > "build/$name.log" 2>&1 \
    || { grep -E ": error: |Executed .* tests?|\*\* TEST" "build/$name.log" || tail -60 "build/$name.log"; echo "The $name tests failed. See build/$name.log and build/$name.xcresult."; exit 1; }
  grep -E "Executed .* tests?" "build/$name.log" | tail -1
}
check logic -only-testing:CoachTests
taps=()
for name in "$@"; do [ "$name" = logic ] || taps+=("-only-testing:CoachUITests/FlowTests/$name"); done
[ $# -gt 0 ] || taps=(-only-testing:CoachUITests)
[ ${#taps[@]} = 0 ] || check taps "${taps[@]}"
# What passed on which commit, for Tools/release.sh.
what="logic"; for name in "$@"; do [ "$name" = logic ] || what+=" $name"; done; [ $# -gt 0 ] || what="every test"
[ -z "$tested" ] || [ "$(git rev-parse HEAD)" != "$tested" ] || [ -n "$(git status --porcelain)" ] || echo "$tested $what" >> build/tested
echo "All of them passed."
