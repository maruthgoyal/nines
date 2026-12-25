#!/bin/bash
# Builds the app and runs its tests, shared out over a few simulators that stay on between runs.
#   Tools/test.sh                  every test
#   Tools/test.sh logic            just the logic tests
#   Tools/test.sh testA testB      the logic tests and the tap-through tests you name
#   SIMULATORS=2 Tools/test.sh     on at most two simulators
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
exec python3 Tools/test.py "$@"
