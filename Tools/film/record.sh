#!/bin/bash
# Films the app in a simulator of its own, one clip per test in UITests/FilmTests.swift.
#   Tools/film/record.sh build                        first, and after every change
#   Tools/film/record.sh testOnboarding testChat ...
# The simulator's id is in build/film/sim. Clips, touches and marks land in build/film/clips. They're not committed.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD/build/film clips=$PWD/build/film/clips id=$(cat build/film/sim)
apps="$HOME/Library/Developer/CoreSimulator/Devices/$id/data/Containers/Data/Application"
mkdir -p "$clips"
run=(-project Coach.xcodeproj -scheme Coach -destination "platform=iOS Simulator,id=$id" -derivedDataPath build/dd)
if [ "$1" = build ]; then
  xcodegen generate --quiet
  xcodebuild build-for-testing "${run[@]}" > build/film/build.log 2>&1 || { grep -E "error:" build/film/build.log | head; exit 1; }
  exit 0
fi
xcrun simctl ui "$id" appearance light
xcrun simctl ui "$id" content_size large
xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3

touches() { ls -t "$apps"/*/Documents/debug/touches.jsonl 2> /dev/null | head -1 || true; }

# The test asks for the camera by writing `roll`, and lets go of it by taking that away.
camera() {
  while :; do
    if [ -f "$root/roll" ]; then
      name=$(cat "$root/roll"); t=$(touches)
      [ -z "$t" ] || : > "$t"
      : > "$root/camera.log"
      xcrun simctl io "$id" recordVideo --codec h264 --force "$clips/$name.mov" 2> "$root/camera.log" & cam=$!
      until grep -q "Recording started" "$root/camera.log"; do sleep 0.01; done
      python3 -c 'import time; print(time.time())' > "$clips/$name.start"
      touch "$root/rolling"
      while [ -f "$root/roll" ]; do sleep 0.05; done
      kill -INT "$cam"; wait "$cam" || true
      t=$(touches); [ -z "$t" ] || cp "$t" "$clips/$name.touches.jsonl"
      rm -f "${root:?}/rolling"
    fi
    sleep 0.03
  done
}
rm -f "${root:?}/roll" "${root:?}/rolling"
camera & camera=$!
trap 'kill $camera 2> /dev/null || true' EXIT
only=(); for t in "$@"; do only+=("-only-testing:CoachUITests/FilmTests/$t"); done
TEST_RUNNER_FILM=$root xcodebuild test-without-building "${run[@]}" -parallel-testing-enabled NO "${only[@]}" > build/film/run.log 2>&1 || { grep -E "error:|failed" build/film/run.log | head -20; exit 1; }
grep -E "Executed" build/film/run.log | tail -1
