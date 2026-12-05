#!/bin/bash
# Compile Feuillet et l'emballe en vraie app macOS : build/Feuillet.app
#   ./scripts/build-app.sh            → compile
#   ./scripts/build-app.sh --open     → compile et lance
#   ./scripts/build-app.sh --install  → compile et copie dans /Applications
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/assemble.sh

# Sans produit précisé, swift build compile l'app et l'extension Quick Look.
swift build -c release
APP="build/Feuillet.app"
assemble_app "$(swift build -c release --show-bin-path)" "${APP}"

# Signature locale (ad hoc) : suffisante pour lancer l'app sur ce Mac.
sign_app "${APP}" --sign - >/dev/null

echo "✓ ${APP}"

case "${1:-}" in
  --open)
    open "${APP}"
    ;;
  --install)
    rm -rf "/Applications/Feuillet.app"
    cp -R "${APP}" "/Applications/Feuillet.app"
    # Fait connaître au système la nouvelle app, ses types de fichiers et son extension Quick Look.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Feuillet.app"
    qlmanage -r >/dev/null 2>&1 || true
    echo "✓ /Applications/Feuillet.app"
    ;;
esac
