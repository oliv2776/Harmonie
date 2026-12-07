#!/bin/bash
#
# Compile Harmonie natif — réimplémentation arm64 de Harmony Desktop (sans Rosetta).
#
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Harmonie natif.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> compilation (arm64)"
mkdir -p .tmp .cache
echo "==> compilation du module USB (C)"
clang -O2 -c ../shared/usbreset.c -o .cache/usbreset.o \
  -framework IOKit -framework CoreFoundation

echo "==> compilation (arm64)"
TMPDIR="$PWD/.tmp" swiftc -O -wmo -swift-version 5 \
  -target arm64-apple-macos14.0 \
  -module-cache-path "$PWD/.cache" \
  -import-objc-header ../shared/HarmonyUSBReset.h \
  -framework Cocoa -framework WebKit -framework IOKit \
  -o "$APP/Contents/MacOS/HarmonieNatif" \
  Sources/*.swift ../shared/HarmonyHID.swift ../shared/HarmonyIdentify.swift ../shared/Harmonie.swift \
  .cache/usbreset.o

cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
/usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> signature ad hoc"
codesign --force --sign - "$APP" 2>&1 | tail -1

echo "==> architecture"
lipo -info "$APP/Contents/MacOS/HarmonieNatif"

echo "OK → $APP"
