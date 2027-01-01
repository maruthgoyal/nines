#!/bin/bash
# Gets the coach's voices, which the app carries with it: Kokoro 82M (86 MB), and Gradium's Phonon 31M (128 MB) as the backup.
# Both are for Core ML and Apache-2.0. Always the same version, and every file is checked. They aren't in git, so run this once in a new checkout.
set -euo pipefail
tools=$(cd "$(dirname "$0")" && pwd)
# One change to Phonon: 1,024 bytes that set the model's own speaking rate (duration_delta) to 0.5 instead of 0, for a calmer pace.
pace=$tools/voice-pace.bin weights=pocket_state.mlmodelc/weights/weight.bin at=33164800 before=cbe7fe8d1843021a9ad2995fda682ef85f949290ef65a58b8976b2c2e2a64502
right() { [ -f "$1" ] && echo "$2  $1" | shasum -a 256 --check --status; }

get() {
  cd "$tools/../Models/$1"
  while read -r sum file; do
    right "$file" "$sum" && continue
    mkdir -p "$(dirname "$file")"
    curl --fail --silent --show-error --location --retry 3 --output "$file.part" "$2/$file"
    if [ "$file" = "$weights" ] && right "$file.part" "$before"; then dd if="$pace" of="$file.part" bs=512 seek=$((at / 512)) conv=notrunc status=none; fi
    right "$file.part" "$sum" || { rm -f "$file.part"; echo "$file isn't the file it should be, so it wasn't kept." >&2; exit 1; }
    mv "$file.part" "$file"
  done < files.sha256
}
get Kokoro https://huggingface.co/FluidInference/kokoro-82m-coreml/resolve/2a6fab11d9a58509115c37b56a82a1b3357893b9
get Phonon https://huggingface.co/FluidInference/pocket-tts-coreml/resolve/c2e998e269e4d4b51f74061faddb8450cd8f9a9a/phonon/phonon-31m-en
echo "The coach's voices are in Models."
