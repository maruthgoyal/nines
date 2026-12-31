#!/bin/bash
# Gets the coach's voice, 128 MB, which the app carries with it: Gradium's Phonon 31M for Core ML, Apache-2.0.
# Always the same version, and every file is checked. It isn't in git, so run this once in a new checkout.
set -euo pipefail
cd "$(dirname "$0")/../Models/Phonon"
from=https://huggingface.co/FluidInference/pocket-tts-coreml/resolve/c2e998e269e4d4b51f74061faddb8450cd8f9a9a/phonon/phonon-31m-en
right() { [ -f "$1" ] && echo "$2  $1" | shasum -a 256 --check --status; }

while read -r sum file; do
  right "$file" "$sum" && continue
  mkdir -p "$(dirname "$file")"
  curl --fail --silent --show-error --location --retry 3 --output "$file.part" "$from/$file"
  right "$file.part" "$sum" || { rm -f "$file.part"; echo "$file isn't the file it should be, so it wasn't kept." >&2; exit 1; }
  mv "$file.part" "$file"
done < files.sha256
echo "The coach's voice is in Models/Phonon."
