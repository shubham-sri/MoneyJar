#!/bin/bash
# Runs the Android app's checks. On a Mac its tests also sync with the Mac app's own code. Needs JDK 17 or later and the Android SDK.
# Usage: scripts/check-android.sh [folder for screen pictures]
set -uo pipefail
cd "$(dirname "$0")/.."
export MONEYJAR_SHOTS="${1:-}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
WORK="$(mktemp -d)"
MACS=()
trap '[ ${#MACS[@]} -gt 0 ] && kill "${MACS[@]}" 2>/dev/null; rm -rf "$WORK"' EXIT

if [ "$(uname)" = Darwin ]; then
  swift build --product MacCheck --scratch-path .build/maccheck > "$WORK/build" 2>&1 || { grep error: "$WORK/build"; exit 1; }
  # Compile first, so the Mac's five-minute codes aren't used up by the build. Each code connects one phone, and two tests need one.
  ./android/gradlew -q -p android :core:testClasses :app:compileDebugUnitTestKotlin || exit 1
  for N in 1 2; do .build/maccheck/debug/MacCheck > "$WORK/mac$N" & MACS+=($!); done
  for _ in $(seq 100); do grep -q '^READY' "$WORK/mac1" && grep -q '^READY' "$WORK/mac2" && break; sleep 0.1; done
  grep -q '^READY' "$WORK/mac1" && grep -q '^READY' "$WORK/mac2" || { echo "The Mac side didn't start"; exit 1; }
  MONEYJAR_MAC="$(cat "$WORK/mac1")" MONEYJAR_MAC_2="$(cat "$WORK/mac2")"
  export MONEYJAR_MAC MONEYJAR_MAC_2
fi
./android/gradlew -p android :core:test :app:testDebugUnitTest --continue && echo "All checks passed" || { echo "CHECKS FAILED"; exit 1; }
