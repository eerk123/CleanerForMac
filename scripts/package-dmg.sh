#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CleanerDuplicateAnalyzer"
DISPLAY_NAME="Cleaner Duplicate Analyzer"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
DMG="$DIST/${APP_NAME}.dmg"
STAGE="$DIST/dmg-stage"

cd "$ROOT"

echo "Building universal release binary..."
swift build -c release --arch arm64 --arch x86_64

BINARY=""
for candidate in \
  "$ROOT/.build/apple/Products/Release/$APP_NAME" \
  "$ROOT/.build/release/$APP_NAME"
do
  if [[ -f "$candidate" ]]; then
    BINARY="$candidate"
    break
  fi
done

if [[ -z "$BINARY" ]]; then
  echo "Could not find release binary for $APP_NAME" >&2
  exit 1
fi

echo "Using binary: $BINARY"
file "$BINARY"

echo "Creating .app bundle..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"
chmod +x "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/packaging/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP"

echo "Staging DMG contents..."
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

echo "Creating DMG..."
rm -f "$DMG"
hdiutil create \
  -volname "$DISPLAY_NAME" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$DMG"

rm -rf "$STAGE"

echo
echo "Done."
echo "  App: $APP"
echo "  DMG: $DMG"
ls -lh "$DMG"
