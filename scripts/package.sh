#!/bin/bash
# Fabrique Feuillet.app (Apple Silicon + Intel) et build/Feuillet-<version>.dmg, prêts à distribuer.
#
#   bash scripts/package.sh
#       Signature locale (ad hoc). Le DMG s'installe, mais Gatekeeper bloque l'app au premier
#       lancement chez les autres : ils doivent passer par Réglages Système › Confidentialité
#       et sécurité › « Ouvrir quand même ».
#
#   SIGN_ID="Developer ID Application: Prénom Nom (TEAMID)" NOTARY_PROFILE=feuillet bash scripts/package.sh
#       Signature Developer ID + notarisation Apple : l'app s'ouvre normalement partout.
#       Prérequis (une seule fois) :
#         - un certificat « Developer ID Application » dans le trousseau (compte Apple Developer payant) ;
#         - xcrun notarytool store-credentials feuillet --apple-id <identifiant> --team-id <TEAMID>
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/assemble.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Info.plist)
APP="build/Feuillet.app"
DMG="build/Feuillet-${VERSION}.dmg"
STAGE="build/dmg"

# Apple ne notarise que ce qui est signé avec un certificat « Developer ID Application ».
if [ -n "${NOTARY_PROFILE:-}" ]; then
  case "${SIGN_ID:-}" in
    "Developer ID Application:"*) ;;
    *)
      echo "✗ SIGN_ID doit être un certificat « Developer ID Application: … (TEAMID) » pour la notarisation."
      echo "  Certificats disponibles sur ce Mac :"
      security find-identity -v -p codesigning || true
      exit 1
      ;;
  esac
fi

echo "→ Compilation (universelle, release)…"
swift build -c release --arch arm64 --arch x86_64

echo "→ Assemblage de ${APP}…"
rm -rf "${STAGE}" "${DMG}"
assemble_app "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)" "${APP}"

if [ -n "${SIGN_ID:-}" ]; then
  echo "→ Signature Developer ID…"
  sign_app "${APP}" --options runtime --timestamp --sign "${SIGN_ID}"
else
  echo "→ Signature locale (ad hoc)…"
  sign_app "${APP}" --sign -
fi
codesign --verify --strict --deep "${APP}"

echo "→ Création de ${DMG}…"
mkdir -p "${STAGE}"
cp -R "${APP}" "${STAGE}/"
ln -s /Applications "${STAGE}/Applications"
hdiutil create -volname "Feuillet ${VERSION}" -srcfolder "${STAGE}" -ov -format UDZO -quiet "${DMG}"
rm -rf "${STAGE}"

if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --timestamp --sign "${SIGN_ID}" "${DMG}"
fi

if [ -n "${SIGN_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "→ Notarisation (quelques minutes)…"
  OUT=$(xcrun notarytool submit "${DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait 2>&1 | tee /dev/stderr)
  if ! echo "${OUT}" | grep -q "status: Accepted"; then
    # notarytool sort sans erreur même quand Apple refuse : on affiche le détail du refus et on s'arrête.
    ID=$(echo "${OUT}" | awk '/^ *id:/ {print $2; exit}')
    echo "✗ Notarisation refusée par Apple. Détail :"
    if [ -n "${ID}" ]; then
      xcrun notarytool log "${ID}" --keychain-profile "${NOTARY_PROFILE}"
    fi
    exit 1
  fi
  xcrun stapler staple "${DMG}"
  echo "✓ ${DMG} — signé et notarisé, distribuable tel quel."
elif [ -n "${SIGN_ID:-}" ]; then
  echo "✓ ${DMG} — signé, mais pas notarisé (NOTARY_PROFILE absent) : Gatekeeper le bloquera encore."
else
  echo "✓ ${DMG} — signature locale : les autres Mac demanderont « Ouvrir quand même »."
fi
