#!/bin/bash
# Baut Klappbar aus den Quellen und legt die App nach /Applications.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
APP="$OUT/Klappbar.app"
DEST="/Applications/Klappbar.app"
TARGET="$(uname -m)-apple-macos14.0"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

echo "Kompiliere ..."
xcrun --sdk macosx clang -c -O2 -fobjc-arc -target "$TARGET" -DHIDDENBAR_NATIVE_VISIBILITY=1 \
  Sources/HBNativeVisibilityShim.m -o "$OUT/shim.o"
xcrun --sdk macosx swiftc -O -swift-version 5 -module-name Klappbar -target "$TARGET" \
  -import-objc-header Sources/HBNativeVisibilityShim.h \
  Sources/*.swift "$OUT/shim.o" -o "$APP/Contents/MacOS/Klappbar"
codesign --force --sign - "$APP"

echo "Installiere nach $DEST ..."
pkill -x Klappbar 2>/dev/null && sleep 1 || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
open "$DEST"
echo "Fertig. Der Ordner erscheint in der Menüleiste."
