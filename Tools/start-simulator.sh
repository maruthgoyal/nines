#!/bin/bash
# Starts a simulator and waits until it can deliver notifications.
#   Tools/start-simulator.sh "iPhone 18 Pro" 27.2     or     Tools/start-simulator.sh <id>
#
# A new or restarted simulator looks ready about a minute and a half before its notification
# service is. iOS then never registers an app installed in between: the question about
# notifications comes late, and every alert is turned away with "local client does not exist".
# Starting it here also keeps it running between test runs. xcodebuild shuts down one it started.
set -euo pipefail

id=$1
if [ $# -gt 1 ]; then
  id=$(xcrun simctl list devices available --json | python3 -c '
import json, sys
name, os = sys.argv[1], "iOS-" + sys.argv[2].replace(".", "-")
found = [d["udid"] for r, all in json.load(sys.stdin)["devices"].items() if r.endswith(os) for d in all if d["name"] == name]
print(found[0]) if found else sys.exit(f"There is no {name} simulator with {os}.")' "$1" "$2")
fi

xcrun simctl bootstatus "$id" -b > /dev/null
began=$SECONDS
while [ $((SECONDS - began)) -lt 420 ]; do
  # The line has to come from this start, not from an earlier one.
  home=$(xcrun simctl spawn "$id" launchctl list 2> /dev/null | awk '$3 == "com.apple.SpringBoard" { print $1 }' || true)
  if [[ $home =~ ^[0-9]+$ ]]; then
    ready=$(xcrun simctl spawn "$id" log show --last 1h --style compact --predicate \
      "processID == $home AND eventMessage CONTAINS 'notificationSourcesDidInstall' AND eventMessage CONTAINS 'initialLoad=1'" 2> /dev/null | grep -c 'initialLoad=1' || true)
    if [ "$ready" -gt 0 ]; then echo "The simulator is ready after $((SECONDS - began)) more seconds."; exit 0; fi
    # Running for an hour or more: the line may be gone from the log, and the service is long up.
    if [[ $(ps -o etime= -p "$home" | tr -d ' ') =~ ^([0-9]+-)?[0-9]+:[0-9]+:[0-9]+$ ]]; then echo "The simulator has been running for a while."; exit 0; fi
  fi
  sleep 3
done
echo "The simulator's notification service didn't start within 7 minutes."
exit 1
