#!/bin/bash
# Crea dist/TouchMac-<versione>.pkg, che installa TouchMac.app in /Applicazioni.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
# Per i pacchetti da distribuire la firma è "ad hoc" (-): il certificato Apple Development
# contiene l'email dello sviluppatore. Per usare un certificato: TOUCHMAC_SIGN="nome" ./make_pkg.sh
export TOUCHMAC_SIGN="${TOUCHMAC_SIGN:--}"
./build.sh

rm -rf build/pkgroot dist && mkdir -p build/pkgroot dist
cp -R build/TouchMac.app build/pkgroot/
xattr -cr build/pkgroot          # niente file "._" nel pacchetto
export COPYFILE_DISABLE=1

# Installa sempre in /Applications, anche se esiste un'altra copia dell'app altrove.
pkgbuild --analyze --root build/pkgroot build/components.plist
plutil -replace 0.BundleIsRelocatable -bool NO build/components.plist

pkgbuild --root build/pkgroot \
  --component-plist build/components.plist \
  --identifier local.touchmac.pkg \
  --version "$VERSION.$BUILD" \
  --install-location /Applications \
  "dist/TouchMac-$VERSION-b$BUILD.pkg"

echo "Pacchetto: $(pwd)/dist/TouchMac-$VERSION-b$BUILD.pkg"
