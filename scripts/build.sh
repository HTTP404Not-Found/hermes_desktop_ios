#!/bin/sh
# Build HermesIOS for the iOS simulator and print only what matters.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

DEVICE="${DEVICE:-iPhone 17}"
LOG=/tmp/hermes-ios-build.log

xcodebuild \
  -project HermesIOS.xcodeproj \
  -scheme HermesIOS \
  -configuration Debug \
  -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath /tmp/hermes-ios-dd \
  build > "$LOG" 2>&1 || true

echo "=== ERRORS ==="
grep -E "error:" "$LOG" | sed 's|/Users/you/Documents/hermes_ios/||' | sort -u | head -80
echo
echo "=== WARNINGS (first 20) ==="
grep -E "warning:" "$LOG" | sed 's|/Users/you/Documents/hermes_ios/||' | sort -u | head -20
echo
if grep -q "BUILD SUCCEEDED" "$LOG"; then
  echo "BUILD SUCCEEDED"
else
  echo "BUILD FAILED  (full log: $LOG)"
  grep -c "error:" "$LOG" | sed 's/^/error count: /'
fi
