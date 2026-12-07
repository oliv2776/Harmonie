#!/bin/bash
# Construit « Harmonie indé » : application autonome, sans page web ni serveur.
set -e
cd "$(dirname "$0")"
APP="build/Harmonie indé.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .cache .tmp
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Harmonie indé</string>
  <key>CFBundleDisplayName</key><string>Harmonie indé</string>
  <key>CFBundleIdentifier</key><string>com.local.harmonieinde</string>
  <key>CFBundleExecutable</key><string>HarmonieInde</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
clang -O2 -c ../shared/usbreset.c -o .cache/usbreset.o \
  -framework IOKit -framework CoreFoundation 2>/dev/null || \
clang -O2 -c ../shared/usbreset.c -o .cache/usbreset.o

TMPDIR="$PWD/.tmp" swiftc -O -swift-version 5 \
  -target arm64-apple-macos14.0 \
  -module-cache-path .cache \
  -import-objc-header ../shared/HarmonyUSBReset.h \
  -framework Cocoa -framework SwiftUI -framework Foundation -framework IOKit \
  -o "$APP/Contents/MacOS/HarmonieInde" \
  Sources/*.swift ../shared/HarmonyHID.swift ../shared/HarmonyIdentify.swift ../shared/Harmonie.swift \
  .cache/usbreset.o
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Icônes officielles des activités (extraites du sprite de l'application Logitech)
rm -rf "$APP/Contents/Resources/icones"
mkdir -p "$APP/Contents/Resources/icones"
cp Resources/icones/*.png Resources/icones/*.json "$APP/Contents/Resources/icones/" 2>/dev/null || true
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "OK → $APP"
