#!/bin/bash
# Compila build/TouchMac.app (universale: Intel + Apple Silicon).
# Serve Xcode o i Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
# Numero di build: cresce a ogni commit, per distinguere le prove con la stessa versione
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP="build/TouchMac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

for ARCH in x86_64 arm64; do
  swiftc -O -target "$ARCH-apple-macos11.0" -o "build/obj/TouchMac-$ARCH" Sources/*.swift \
    -framework Cocoa -framework IOKit -framework ApplicationServices -framework ServiceManagement -framework CoreMIDI
done
lipo -create -output "$APP/Contents/MacOS/TouchMac" build/obj/TouchMac-x86_64 build/obj/TouchMac-arm64

iconutil -c icns Resources/TouchMac.iconset -o "$APP/Contents/Resources/TouchMac.icns"
cp Resources/MenuBarIcon.png Resources/MenuBarIcon@2x.png "$APP/Contents/Resources/"
cp -R Resources/VirtualDJ "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.touchmac</string>
  <key>CFBundleName</key><string>TouchMac</string>
  <key>CFBundleDisplayName</key><string>TouchMac</string>
  <key>CFBundleExecutable</key><string>TouchMac</string>
  <key>CFBundleIconFile</key><string>TouchMac</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>TouchMac, licenza MIT</string>
</dict></plist>
PLIST

# Firma stabile: usa il primo certificato "Apple Development" se c'è (così il permesso
# Accessibilità non si perde a ogni ricompilazione), altrimenti firma temporanea.
# Per forzare un'identità: TOUCHMAC_SIGN="nome certificato" ./build.sh
IDENTITY="${TOUCHMAC_SIGN:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Firmato con: ${IDENTITY:-firma temporanea}"
echo "Pronto: $(pwd)/$APP (versione $VERSION, build $BUILD)"
