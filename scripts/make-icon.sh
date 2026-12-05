#!/bin/bash
# Fabrique Support/AppIcon.icns et Support/Icon/AppIcon-1024.png à partir du dessin de
# Sources/Feuillet/AppIconArt.swift (icône standard), pour que le Finder et l'app montrent la même.
#   bash scripts/make-icon.sh
set -euo pipefail

cd "$(dirname "$0")/.."

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT

swiftc -O -o "${WORK}/render" scripts/icon/main.swift Sources/Feuillet/AppIconArt.swift
mkdir -p "${WORK}/AppIcon.iconset"
"${WORK}/render" encre "${WORK}/AppIcon.iconset"
mv "${WORK}/AppIcon.iconset/AppIcon-1024.png" Support/Icon/AppIcon-1024.png
iconutil -c icns -o Support/AppIcon.icns "${WORK}/AppIcon.iconset"

# Les calques pour Icon Composer, refaits du même dessin.
swiftc -O -o "${WORK}/layers" scripts/icon/layers/main.swift Sources/Feuillet/AppIconArt.swift
"${WORK}/layers" Support/Icon

echo "✓ Support/AppIcon.icns et calques de Support/Icon"
