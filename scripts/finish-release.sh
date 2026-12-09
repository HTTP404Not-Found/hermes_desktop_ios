#!/bin/sh
# Build, test and publish the iOS app in one go.
#
#   sh scripts/finish-release.sh            # verify, package, publish to v1.0
#   SKIP_PUBLISH=1 sh scripts/finish-release.sh   # verify and package only
#   SKIP_UI_TESTS=1 sh scripts/finish-release.sh  # package & publish without UI
#     tests. Use it when the simulator runtime is missing: the release notes
#     must then say the UI tests did not run.
#
# Needs a working Xcode toolchain: `xcodebuild` must be able to write its
# DerivedData, and the simulator runtime must be installed. Both are checked
# first so a broken environment fails in one second instead of halfway through.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

DEVICE="${DEVICE:-iPhone 17}"
DERIVED="${DERIVED:-$ROOT/.build-dd}"
LOG=/tmp/hermes-finish-release.log

say() { printf '\n=== %s ===\n' "$1"; }

say "環境檢查"
if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild 不能運作（常見原因：/var/folders 下的暫存目錄被 SIP 凍結，或 Xcode 工具鏈未完成安裝）。" >&2
  echo "請重新開機後再試。" >&2
  exit 1
fi
if [ "${SKIP_UI_TESTS:-0}" = "1" ]; then
  echo "SKIP_UI_TESTS=1：跳過模擬器檢查、模擬器建置與 UI 測試，只打包發佈。" >&2
else
  if ! xcrun simctl list devices available 2>/dev/null | grep -q "$DEVICE"; then
    echo "找不到模擬器 '$DEVICE'。需要先下載 iOS runtime：" >&2
    echo "  xcodebuild -downloadPlatform iOS" >&2
    exit 1
  fi

  say "建置（供 UI 測試）"
  xcodebuild -project HermesIOS.xcodeproj -scheme HermesIOS -configuration Debug \
    -destination "platform=iOS Simulator,name=$DEVICE" \
    -derivedDataPath "$DERIVED" build > "$LOG" 2>&1 || {
    grep -E "error:" "$LOG" | head -20
    exit 1
  }
  echo "建置成功"

  say "UI 測試"
  sh scripts/verify-ui.sh
fi

say "打包"
sh scripts/build-ipa.sh

if [ "${SKIP_PUBLISH:-0}" = "1" ]; then
  say "略過發佈（SKIP_PUBLISH=1）"
  exit 0
fi

say "發佈"
git add -A
git commit -m "更新 v1.0" || echo "沒有新的變更"
git push origin main
git tag -f v1.0 HEAD
git push --force origin refs/tags/v1.0
gh release delete-asset v1.0 HermesIOS-unsigned.ipa --yes >/dev/null 2>&1 || true
gh release upload v1.0 build/HermesIOS-unsigned.ipa
gh release edit v1.0 --notes-file docs/RELEASE_NOTES.md

say "驗證"
shasum -a 256 build/HermesIOS-unsigned.ipa
curl -sIL https://github.com/HTTP404Not-Found/hermes_desktop_ios/releases/download/v1.0/HermesIOS-unsigned.ipa \
  | grep -iE "^HTTP/|^content-length"
echo "完成：https://github.com/HTTP404Not-Found/hermes_desktop_ios/releases/tag/v1.0"
