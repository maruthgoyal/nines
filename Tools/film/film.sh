#!/bin/bash
# Builds the film tool for macOS from the app's own cloth and runs it. Film the clips first, with record.sh.
#   Tools/film/film.sh render film/nines-ad.mp4          the whole film
#   Tools/film/film.sh look build/film/look.jpg 4 400 7.5 7.6 8     frames at those times, before rendering
# What's in it is in timeline.json: which clip, from which moment, how fast, what's pushed in on, the words and the cloth.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build/film
if [ ! -x build/film/film ] || [ -n "$(find Tools/film/main.swift Shared -newer build/film/film -name '*.swift')" ]; then
  sdk=$(xcrun --sdk macosx --show-sdk-path) ios=System/iOSSupport
  swiftc -O -swift-version 5 -target arm64-apple-ios26.0-macabi -sdk "$sdk" -Fsystem "$sdk/$ios/System/Library/Frameworks" -I "$sdk/$ios/usr/lib/swift" -L "$sdk/$ios/usr/lib/swift" \
    Shared/Theme.swift Shared/Cloth.swift Shared/Fabric.swift Shared/Patchwork.swift Tools/film/main.swift -o build/film/film
fi
build/film/film "$@"
