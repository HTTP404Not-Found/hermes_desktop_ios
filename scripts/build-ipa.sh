#!/bin/sh
# Build an IPA for a real iPhone.
#
#   sh scripts/build-ipa.sh                       # uses the signing team Xcode already knows
#   TEAM=ABCDE12345 sh scripts/build-ipa.sh       # pin the team
#   BUNDLE_ID=com.you.hermesios sh scripts/build-ipa.sh
#
# Without a signing identity the script still produces an IPA, but it is
# UNSIGNED: iOS refuses to install it. It is only useful as input to a
# sideloading tool that re-signs with your own Apple ID.
#
# A signed build needs, on this Mac:
#   1. Xcode → Settings → Accounts → your Apple ID (a free personal team works)
#   2. the iPhone connected by cable, trusted, Developer Mode on
#   (a paid team additionally allows ad-hoc export and longer-lived profiles)
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

SCHEME="HermesIOS"
CONFIGURATION="${CONFIGURATION:-Release}"
BUNDLE_ID="${BUNDLE_ID:-}"
TEAM="${TEAM:-}"
OUT="${OUT:-$PWD/build}"
ARCHIVE="$OUT/HermesIOS.xcarchive"
EXPORT_DIR="$OUT/export"

mkdir -p "$OUT"
rm -rf "$ARCHIVE" "$EXPORT_DIR"

# The team Xcode would pick for this project, if the user did not name one.
if [ -z "$TEAM" ]; then
  TEAM=$(xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" -showBuildSettings 2>/dev/null \
    | sed -n 's/^ *DEVELOPMENT_TEAM = //p' | head -1)
fi

if [ -z "$TEAM" ]; then
  TEAM=$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"Apple Development: .*(\([A-Z0-9]\{10\}\))".*/\1/p' | head -1)
fi

IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null | tail -1)

if [ -z "$TEAM" ] || echo "$IDENTITIES" | grep -q "0 valid identities"; then
  echo "沒有可用的簽章身分，改為產出未簽章 IPA。"
  echo "（Xcode → Settings → Accounts 加入 Apple ID 後，重跑本腳本就會簽章。）"
  DEVICE_FLAGS="CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="
  SIGNED=no
else
  echo "使用簽章團隊 $TEAM"
  DEVICE_FLAGS="-allowProvisioningUpdates"
  SIGNED=yes
fi

BUILD_SETTINGS=""
if [ -n "$BUNDLE_ID" ]; then
  BUILD_SETTINGS="PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID"
fi

# shellcheck disable=SC2086
xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" -configuration "$CONFIGURATION" \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" \
  $DEVICE_FLAGS $BUILD_SETTINGS archive > "$OUT/archive.log" 2>&1 || {
    echo "封存失敗，最後幾行："
    tail -20 "$OUT/archive.log"
    exit 1
  }

if [ "$SIGNED" = "yes" ]; then
  cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>development</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM</string>
  <key>destination</key><string>export</string>
</dict>
PLIST

  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates \
    > "$OUT/export.log" 2>&1 || {
      echo "匯出失敗，最後幾行："
      tail -20 "$OUT/export.log"
      exit 1
    }
  IPA=$(find "$EXPORT_DIR" -name '*.ipa' | head -1)
  cp "$IPA" "$OUT/HermesIOS.ipa"
  echo "已簽章 IPA：$OUT/HermesIOS.ipa"
  echo "安裝：xcrun devicectl device install app --device <UDID> \"$OUT/HermesIOS.ipa\""
else
  STAGE=$(mktemp -d)
  mkdir -p "$STAGE/Payload"
  cp -R "$ARCHIVE/Products/Applications/HermesIOS.app" "$STAGE/Payload/"
  (cd "$STAGE" && zip -qry "$OUT/HermesIOS-unsigned.ipa" Payload)
  rm -rf "$STAGE"
  echo "未簽章 IPA：$OUT/HermesIOS-unsigned.ipa"
  echo "iOS 不會安裝這份檔案；要用簽章工具（Xcode、Sideloadly、AltStore）以你自己的 Apple ID 重簽。"
fi
