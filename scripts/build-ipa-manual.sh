#!/bin/sh
# Fallback IPA builder for environments where xcodebuild cannot archive.
#
# `xcodebuild -archive` fails in sandboxes (module cache writes, the temp
# dir, the simulator service); this script assembles the same unsigned IPA by
# hand:
#
#   1. compile every Swift file with the toolchain — the @Observable macros
#      need -plugin-path, exactly like the type-check pass,
#   2. materialize Info.plist from Config/Info.plist (bundle id, version,
#      MinimumOSVersion, device family) with plistlib,
#   3. copy the bundled fonts, generate the flat app icons from the 1024
#      master, and carry the compiled Assets.car from a real Xcode build
#      (actool cannot run in every sandbox; the car is what iOS 17 reads),
#   4. zip the Payload into build/HermesIOS-unsigned.ipa.
#
# The result is unsigned like the archived one: re-sign it with your own
# Apple ID (Sideloadly / AltStore) before installing.
#
#     sh scripts/build-ipa-manual.sh            # full build (compile + bundle)
#     SKIP_COMPILE=1 sh scripts/build-ipa-manual.sh   # rebundle only
#
# Verified 2026-12-13: produced the unsigned IPA shipped with the v1.0.5
# release (arm64, platform iOS 17.0, bundle id ai.nous.hermes.ios).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

BUILD="$ROOT/build/manual"
APP="$BUILD/Payload/HermesIOS.app"
OUT="$ROOT/build/HermesIOS-unsigned.ipa"
TC=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain
IP=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins
SDK=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
VERSION=$(grep -m1 'MARKETING_VERSION = ' HermesIOS.xcodeproj/project.pbxproj | sed -E 's/.*MARKETING_VERSION = ([0-9.]+);.*/\1/')
BUILD_NUMBER=$(grep -m1 'CURRENT_PROJECT_VERSION = ' HermesIOS.xcodeproj/project.pbxproj | sed -E 's/.*CURRENT_PROJECT_VERSION = ([0-9]+);.*/\1/')

mkdir -p "$BUILD"
if [ "${SKIP_COMPILE:-0}" != "1" ]; then
  find HermesIOS -name '*.swift' | sort > "$BUILD/files.txt"
  xcrun --sdk iphoneos swiftc \
    -target arm64-apple-ios17.0 -O -sdk "$SDK" \
    -plugin-path "$IP" -plugin-path "$TC/usr/lib/swift/host/plugins" \
    -o "$BUILD/HermesIOS" $(cat "$BUILD/files.txt")
fi

rm -rf "$BUILD/Payload"
mkdir -p "$APP"
cp "$BUILD/HermesIOS" "$APP/HermesIOS"
cp HermesIOS/Resources/Fonts/*.ttf "$APP/"
python3 -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); d["CFBundleDevelopmentRegion"]="en"; d["CFBundleExecutable"]="HermesIOS"; d["CFBundleIdentifier"]="ai.nous.hermes.ios"; d["CFBundleName"]="HermesIOS"; d["CFBundleShortVersionString"]=sys.argv[3]; d["CFBundleVersion"]=sys.argv[4]; d["MinimumOSVersion"]="17.0"; d["UIDeviceFamily"]=[1,2]; d["CFBundleSupportedPlatforms"]=["iPhoneOS"]; d["CFBundleIcons"]={"CFBundlePrimaryIcon":{"CFBundleIconFiles":["AppIcon60x60"],"CFBundleIconName":"AppIcon"}}; d["CFBundleIcons~ipad"]={"CFBundlePrimaryIcon":{"CFBundleIconFiles":["AppIcon60x60","AppIcon76x76"],"CFBundleIconName":"AppIcon"}}; d["NSAccentColorName"]="AccentColor"; plistlib.dump(d, open(sys.argv[2],"wb"))' \
  "$ROOT/Config/Info.plist" "$APP/Info.plist" "$VERSION" "$BUILD_NUMBER"
python3 scripts/make-ios-icons.py \
  HermesIOS/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png "$APP"

# The app icon itself: iOS 17 reads the compiled asset catalog, so the car
# from a real Xcode build of this project is carried into the bundle (the
# flat PNGs above stay as the legacy fallback the plist keys name). The
# catalog last changed 2026-12-04 and the car is newer; regenerate it with
# an Xcode archive whenever Assets.xcassets changes again.
CAR_SRC=""
for candidate in \
  "$ROOT/build/ipa-stage/Payload/HermesIOS.app/Assets.car" \
  "$HOME/Library/Developer/Xcode/DerivedData"/HermesIOS-*/Build/Intermediates.noindex/ArchiveIntermediates/HermesIOS/IntermediateBuildFilesPath/HermesIOS.build/Release-iphoneos/HermesIOS.build/assetcatalog_output/thinned/Assets.car \
  "$ROOT/scripts/assets/Assets.car"; do
  if [ -f "$candidate" ]; then
    CAR_SRC="$candidate"
    break
  fi
done
if [ -n "$CAR_SRC" ]; then
  cp "$CAR_SRC" "$APP/Assets.car"
  echo "icon: Assets.car from $CAR_SRC"
else
  echo "warning: no Assets.car found — the home-screen icon stays generic" >&2
fi

cd "$BUILD"
rm -f "$OUT"
zip -qry "$OUT" Payload
echo "built $OUT"
