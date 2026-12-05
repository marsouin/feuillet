# Icône de Feuillet

Un guillemet ouvrant en pixels, suivi du curseur (un tiret bas, comme dans un terminal) : le début d'une réplique.

- `../AppIcon.icns` : l'icône utilisée par les scripts de compilation (toutes tailles, de 16 à 1024 px). Elle se refait avec `bash scripts/make-icon.sh`, à partir du dessin de `Sources/Feuillet/AppIconArt.swift` (icône « Encre »), qui sert aussi aux autres coloris proposés dans les réglages.
- `AppIcon-1024.png` : le rendu de référence, produit par le même script.
- `calque-1-guillemets` et `calque-2-curseur` (SVG et PNG, toile de 1024 px, sans effets) : les calques à importer dans Icon Composer pour une icône Liquid Glass. Le fond se règle dans Icon Composer : dégradé vertical de `#3A3A3A` (en haut) à `#000000`, atteint à 58 % de la hauteur. Guillemet `#FFFFFF`, curseur `#E52B2B`.
