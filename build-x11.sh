#!/bin/sh
# Build the native X11/XScreenSaver hack without Lazarus.
# Usage: ./build-x11.sh [output-binary]
set -eu

cd "$(dirname "$0")"

OUT="${1:-digiClockSaver_x11}"
BUILDDIR="${TMPDIR:-/tmp}/clocksaver-fpc-$$"
mkdir -p "$BUILDDIR"
trap 'rm -rf "$BUILDDIR"' EXIT

fpc -Mobjfpc -O2 -Sh -vewn \
  -FU"$BUILDDIR" \
  -o"$OUT" \
  digiClockSaver_x11.lpr

echo "Built: $OUT"
echo "Note: digimono.ttf is embedded in the binary; CLOCKSAVER_FONT overrides it."
