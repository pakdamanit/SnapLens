#!/bin/zsh
# Rebuild + install SnapLens with the stable self-signed identity.
# Run: ./build.sh
set -e
cd "$(dirname "$0")"

IDENTITY="SnapLens Self-Sign"
DERIVED="build"
CONFIG="Release"
APP="$DERIVED/Build/Products/$CONFIG/SnapLens.app"

echo ">> xcodegen"
xcodegen generate >/dev/null

echo ">> xcodebuild ($CONFIG)"
xcodebuild -project SnapLens.xcodeproj -scheme SnapLens \
  -configuration "$CONFIG" -derivedDataPath "$DERIVED" \
  clean build CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Automatic \
  >/dev/null

echo ">> codesign ($IDENTITY)"
codesign --force --deep --options runtime --sign "$IDENTITY" "$APP"

echo ">> install to /Applications"
rm -rf /Applications/SnapLens.app
cp -R "$APP" /Applications/SnapLens.app
xattr -cr /Applications/SnapLens.app

echo ">> relaunch"
killall SnapLens 2>/dev/null || true
open /Applications/SnapLens.app
sleep 1
echo "Done. PID: $(pgrep -f 'SnapLens.app/Contents/MacOS/SnapLens' | head -1)"
