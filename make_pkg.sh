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
# Installa sempre l'app del pacchetto, anche se sul Mac c'è una build con un numero più alto.
plutil -replace 0.BundleIsVersionChecked -bool NO build/components.plist

pkgbuild --root build/pkgroot \
  --component-plist build/components.plist \
  --ownership recommended \
  --identifier local.touchmac.pkg \
  --version "$VERSION.$BUILD" \
  --install-location /Applications \
  build/con-utente.pkg

# Privacy: pkgbuild scrive nell'indice il nome dell'utente che compila. L'archivio si ricrea senza.
PKG="dist/TouchMac-$VERSION-b$BUILD.pkg"
rm -rf build/flat && mkdir build/flat
(cd build/flat && xar -xf ../con-utente.pkg && xar --distribution --compression none -cf "../../$PKG" *)
if xar --dump-toc=- -f "$PKG" | grep -E "<(user|group)>"; then echo "L'indice del pacchetto contiene l'utente"; exit 1; fi

echo "Pacchetto: $(pwd)/$PKG"
