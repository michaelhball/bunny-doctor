#!/bin/bash
# Preview new artwork before replacing the approved PNGs used by the build.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-dist/AppIcon.iconset}"
mkdir -p "$out"
for points in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    pixels=$((points * scale))
    rsvg-convert --width "$pixels" --height "$pixels" macos/AppIcon.svg \
      --output "$out/icon_${points}x${points}${suffix}.png"
  done
done
