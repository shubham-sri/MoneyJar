#!/bin/bash
# Runs the unit tests, the Mac app checks and the iPhone app checks side by side. Usage: scripts/check.sh [folder for screen pictures]
set -uo pipefail
cd "$(dirname "$0")/.."
SHOTS="${1:-$(mktemp -d)}"
LOG="$(mktemp -d)"
trap 'rm -rf "$LOG"' EXIT
# Command Line Tools don't always put the testing macros on the search path.
PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
FLAGS=()
[ -d "$PLUGINS" ] && FLAGS=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")

swift test --scratch-path .build/tests ${FLAGS[@]+"${FLAGS[@]}"} > "$LOG/tests" 2>&1 &
TESTS=$!
# `&&` matters: never run an old binary after a failed build.
(swift build --product MoneyJar && MONEYJAR_SNAPSHOTS="$SHOTS" .build/debug/MoneyJar) > "$LOG/flows" 2>&1 &
FLOWS=$!
(swift build --product PhoneCheck --scratch-path .build/phone && .build/phone/debug/PhoneCheck "$SHOTS") > "$LOG/phone" 2>&1 &
PHONE=$!
FAILED=0
wait $TESTS || FAILED=1
wait $FLOWS || FAILED=1
wait $PHONE || FAILED=1
grep -E "error:|✘|✔|skipped" "$LOG/tests"
for PART in flows phone; do
  grep -E "error:|^ok|^skip|^FAIL" "$LOG/$PART"
  grep -q "^FAIL" "$LOG/$PART" && FAILED=1
  grep -q "reached the end" "$LOG/$PART" || FAILED=1
done
[ $FAILED = 0 ] && echo "All checks passed" || echo "CHECKS FAILED"
exit $FAILED
