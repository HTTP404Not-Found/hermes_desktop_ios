#!/bin/sh
# Drive the app in the simulator against the mock gateway and keep one
# screenshot per screen.
#
#   scripts/verify-ui.sh
#   DEVICE="iPad mini (A20 Pro)" scripts/verify-ui.sh
#
# Screenshots land in OUT (default /tmp/hermes-ui-shots) next to the raw result
# bundle, so two runs can be compared.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

DEVICE="${DEVICE:-iPhone 17}"
OUT="${OUT:-/tmp/hermes-ui-shots}"
RESULT="${RESULT:-/tmp/hermes-ui.xcresult}"
ONLY="${ONLY:-HermesIOSUITests}"

mkdir -p "$OUT"
rm -rf "$RESULT"

# The UI test drives the app against the mock, which must be up before launch.
# A mock keeps its state for as long as it runs — every conversation a test
# creates stays in its list — so each run starts from fresh ones.
pkill -f "scripts/mock-gateway.py" 2>/dev/null || true
sleep 1

# One gateway per mode the tests need: the plain one, one that hides its gate
# and refuses everything, one that refuses only the capability calls, one that
# refuses a single call so the app has to recover from it, and one that does
# not stream.
start_mock() {
  port="$1"; shift
  env "$@" MOCK_PORT="$port" python3 scripts/mock-gateway.py > "/tmp/mock-$port.log" 2>&1 &
  sleep 1.5
  # A gateway that could not bind leaves someone else answering on that port,
  # and every test would quietly run against a stale one. The log says which
  # happened: a gateway that came up prints its banner, one that failed to
  # bind leaves a traceback behind. Asking the port is not enough — whatever
  # holds it answers just as well.
  if ! grep -q "mock Hermes gateway on" "/tmp/mock-$port.log"; then
    echo "mock gateway on port $port did not start:" >&2
    tail -5 "/tmp/mock-$port.log" >&2
    exit 1
  fi
}

start_mock 8787
start_mock 8799 MOCK_AUTH=1 MOCK_AUTH_HIDE=1
start_mock 8797 MOCK_AUTH=1 MOCK_DENY_CAPABILITIES=1 MOCK_DEPLOYMENT_TOKEN=t
start_mock 8798 MOCK_AUTH=1 MOCK_FLAKY_BEARER=1 MOCK_SIGNED_IN_TOKEN=flaky-token
start_mock 8796 MOCK_WHOLE_REPLY=1
# One gateway that also sends the gateway's subagent frames, so the shelf
# above the composer can be exercised. It is a separate port because the
# block it raises sits above the composer and would move the controls the
# other tests look for.
start_mock 8795 MOCK_SUBAGENTS=1

xcodebuild test \
  -project HermesIOS.xcodeproj \
  -scheme HermesIOS \
  -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath /tmp/hermes-ios-dd \
  -resultBundlePath "$RESULT" \
  -only-testing:"$ONLY" > /tmp/hermes-ui-test.log 2>&1 || true

grep -E "Test Case .*(passed|failed)|\*\* TEST" /tmp/hermes-ui-test.log || true

rm -rf "$OUT"
mkdir -p "$OUT"
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT" >/dev/null 2>&1 || true

# "<screen-name>_0_<uuid>.png" -> "<screen-name>.png"
python3 - "$OUT" <<'PY'
import json, os, re, shutil, sys

out = sys.argv[1]
manifest = os.path.join(out, "manifest.json")
if not os.path.exists(manifest):
    sys.exit(0)

for run in json.load(open(manifest)):
    for attachment in run.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        source = os.path.join(out, attachment.get("exportedFileName", ""))
        if not name.endswith(".png") or not os.path.exists(source):
            continue
        shutil.copy(source, os.path.join(out, re.sub(r"_\d+_[0-9A-F-]+\.png$", ".png", name)))

for name in sorted(os.listdir(out)):
    if name.endswith(".png") and not re.match(r"^[0-9A-F]{8}-", name):
        print(os.path.join(out, name))
PY
