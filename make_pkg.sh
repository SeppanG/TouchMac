#!/bin/bash
# Crea dist/TouchMac-<versione>.pkg, che installa TouchMac.app in /Applicazioni.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
./build.sh

rm -rf build/pkgroot dist && mkdir -p build/pkgroot dist
cp -R build/TouchMac.app build/pkgroot/

# Installa sempre in /Applications, anche se esiste un'altra copia dell'app altrove.
pkgbuild --analyze --root build/pkgroot build/components.plist
plutil -replace 0.BundleIsRelocatable -bool NO build/components.plist

pkgbuild --root build/pkgroot \
  --component-plist build/components.plist \
  --identifier local.touchmac.pkg \
  --version "$VERSION" \
  --install-location /Applications \
  "dist/TouchMac-$VERSION.pkg"

echo "Pacchetto: $(pwd)/dist/TouchMac-$VERSION.pkg"
