#!/bin/sh
# Build the native no-LCL X11/XScreenSaver backend.
# Usage: ./build-x11.sh [output-binary]
set -eu

cd "$(dirname "$0")"

OUT="${1:-digiClockSaver_x11}"
BUILDDIR="${TMPDIR:-/tmp}/clocksaver-native-x11-$$"
mkdir -p "$BUILDDIR"
trap 'rm -rf "$BUILDDIR"' EXIT

fpc -Mobjfpc -O2 -Sh -vewn \
  -Fi.. \
  -FU"$BUILDDIR" \
  -o"$OUT" \
  digiClockSaver_native.lpr

echo "Built: $OUT"
echo "Note: digimono.ttf is embedded in the binary; CLOCKSAVER_FONT overrides it."
