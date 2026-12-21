#!/bin/sh
# Build the native no-LCL Win32 screensaver (.scr).
# Requires an FPC Windows target (on Windows use fpc.exe; on Linux the
# x86_64-win64 cross-compiler).
# Usage: ./build-win.sh [output-file]
set -eu

cd "$(dirname "$0")"

OUT="${1:-digiClockSaver.scr}"
BUILDDIR="${TMPDIR:-/tmp}/clocksaver-native-win-$$"
mkdir -p "$BUILDDIR"
trap 'rm -rf "$BUILDDIR"' EXIT

fpc -Twin64 -Mobjfpc -O2 -Sh -vewn -WG \
  -Fi.. \
  -FU"$BUILDDIR" \
  -o"$OUT" \
  digiClockSaver_native.lpr

echo "Built: $OUT"
echo "Note: digimono.ttf is embedded in the binary."
