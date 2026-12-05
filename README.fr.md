# Feuillet

Un éditeur d'écriture pour macOS, dans l'esprit d'Ulysses, en SwiftUI natif.
Tes textes restent de simples fichiers Markdown dans un dossier.

[English version](README.md)

**Télécharger** : la dernière version, signée et notarisée, est dans les [Releases](https://github.com/marsouin/feuillet/releases/latest) (DMG, macOS 14 ou plus récent, Apple Silicon et Intel).

## Lancer

Il faut Xcode 16 ou plus récent (macOS 14 minimum).

```bash
git clone https://github.com/marsouin/feuillet.git
cd feuillet
bash scripts/build-app.sh --open      # compile, crée build/Feuillet.app, lance
bash scripts/build-app.sh --install   # idem, puis copie dans /Applications
```

Pour développer : `open Package.swift` ouvre le projet dans Xcode (schéma **Feuillet**, ⌘R).

```bash
swift test    # tests du cœur (stockage, versions, stats, export)
```

## Distribuer

```bash
bash scripts/package.sh    # build/Feuillet-<version>.dmg, app universelle, signature locale
```

Pour que l'app s'ouvre sans avertissement chez les autres, il faut la signer avec un certificat Developer ID et la faire notariser par Apple (compte Apple Developer payant). Le script le fait si on lui donne `SIGN_ID` et `NOTARY_PROFILE` : voir son en-tête.

## Ce que fait l'app

| | |
|---|---|
| **Bibliothèque** | Deux colonnes, comme Writer : la barre latérale montre groupes et feuilles en un seul arbre (⌃⌘S pour la masquer, bord à tirer pour l'élargir), le texte prend le reste. Groupes et sous-groupes ; on glisse une feuille sur une autre pour la placer avant elle, ou sur un groupe pour l'y ranger ; ⌘-clic et ⇧-clic sélectionnent plusieurs feuilles d'un groupe ; ⌥⌘↑ et ⌥⌘↓ passent à la feuille précédente ou suivante. Duplication, fusion de plusieurs feuilles, scission au curseur. « Coller à la suivante » enchaîne deux feuilles sans rupture de chapitre à l'export. |
| **Éditeur** | Markdown dont le balisage s'efface (gris clair), titres et emphases rendus en direct, colonne centrée, police/taille/interligne/largeur réglables, couleur d'accent libre (le rouge de l'icône par défaut, sélecteur maison), trois icônes d'app, teintées de la couleur d'accent dans le Dock, apparence claire ou sombre au choix, fond blanc pur en clair, transparence sur le bureau flouté, à la Writer (forte pour la barre latérale, moindre pour le texte), contraste réglable des traits, du survol et de la sélection, zoom du texte (⌘+, ⌘-, ⌘0), plan des titres discret dans la marge (survol pour les lire, clic pour y aller), mode concentration (⇧⌘F), flou de la fenêtre quand quelqu'un passe (⌘L), balisage masqué hors du paragraphe en cours (⌥⌘B, actif par défaut), machine à écrire (⇧⌘T), paragraphe courant en avant (⇧⌘P), suite automatique des listes. L'interface est en français ou en anglais, au choix dans Réglages › Apparence › Langue (Système, English, Français). |
| **Infos de la feuille** | ⇧⌘I (ou clic droit) : mots, signes, feuillets, temps de lecture, dates, objectif et fichier, dans une bulle sur la ligne de la feuille. La barre latérale, elle, ne montre que les titres. |
| **Palette ⌘P** | Une feuille ou un groupe par son nom (recherche floue, sans tenir compte des accents), un passage dans le texte de toute la bibliothèque, ou n'importe quelle commande. Flèches, Entrée, Échap. Elle remplace la barre d'outils ; un champ « Rechercher » en haut de la barre latérale l'ouvre aussi. |
| **Objectifs et stats** | Objectif par feuille et par groupe (au moins / au plus, mots ou signes, échéance avec rythme quotidien). Mots, signes, feuillets (1 500 signes), temps de lecture. Journal des mots écrits par jour sur 14 jours. |
| **Versions** | Instantané automatique toutes les 5 minutes d'écriture (réglable), versions nommées avec ⌘S, comparaison mot à mot (⇧⌘D) entre deux versions ou avec le texte actuel, au fil du texte ou côte à côte, avec repli des paragraphes inchangés, restauration. L'historique s'éclaircit tout seul ; les versions nommées restent. |
| **Sauvegarde** | Copie complète de la bibliothèque, une fois par jour, dans iCloud Drive (dossier « Sauvegardes Feuillet ») ou un dossier au choix : archive zip, ou image disque chiffrée en AES-256 avec une phrase secrète (ouvrable d'un double-clic, même sans Feuillet). Restauration dans un nouveau dossier, sans toucher à la bibliothèque en cours. |
| **Verrouillage** | Optionnel : Touch ID ou mot de passe du Mac au lancement et après un délai à l'arrière-plan. Masque la fenêtre, ne chiffre pas les fichiers. |
| **Export** | PDF paginé (A4, A5, Letter), ePub 3, HTML, Word, RTF, Markdown. Trois thèmes : Roman, Moderne, Manuscrit. Page de titre, espaces insécables à la française. Aperçu en direct. |
| **Modifications extérieures** | La bibliothèque est surveillée : un fichier ajouté, renommé ou modifié par une autre app (ou par iCloud depuis un autre appareil) apparaît aussitôt, et la feuille ouverte se recharge si tu n'y as rien changé. Sinon, Feuillet demande quelle version garder ; l'autre reste dans l'historique. |
| **Fichiers du Mac** | Feuillet peut être l'app par défaut des fichiers Markdown (Réglages › Bibliothèque). Un fichier de la bibliothèque s'ouvre dans la fenêtre principale ; un autre s'ouvre dans sa propre fenêtre et s'enregistre à sa place (sans versions ni objectifs), avec une alerte si une autre app l'a modifié entre-temps. Dans le Finder, la barre d'espace affiche les `.md` mis en page (extension Quick Look, dans la police système), sans l'en-tête YAML ni les commentaires. |

Annoter sans polluer le texte :

- `::passage::` surligne (⇧⌘H). À l'export, le surlignage est conservé ou retiré, au choix.
- `++note++` glisse un commentaire au fil du texte (⇧⌘M), jamais exporté.
- Une ligne qui commence par `%%` est une note personnelle (⌘/), jamais exportée.

## Où sont mes textes

Par défaut dans `~/Documents/Feuillet` (réglable dans Réglages › Bibliothèque ; un dossier iCloud Drive fonctionne).

```
Feuillet/
  .feuillet/              versions (par feuille) et journal d'écriture
  .feuillet.json          ordre, objectifs et identifiants du dossier
  Une feuille.md
  Roman/
    .feuillet.json
    Chapitre 1.md
```

- Un groupe est un dossier, une feuille est un fichier `.md`. Le fichier porte le titre de la feuille (sa première ligne).
- Tout fichier `.md` déposé dans le dossier apparaît dans l'app : pour venir d'Ulysses, exporte ta bibliothèque en Markdown et copie-la ici.
- Les fichiers cachés ne contiennent que l'ordre, les objectifs et l'historique. Les supprimer ne touche pas aux textes.
- Supprimer une feuille ou un groupe l'envoie dans la corbeille du Finder.

## Code

```
Sources/FeuilletCore/       Foundation pur, testé : modèle, stockage, versions, diff, stats, rendu Markdown (cmark-gfm), HTML/ePub
Sources/Feuillet/           L'app : SwiftUI + un NSTextView (TextKit 1) pour l'éditeur
Sources/FeuilletQuickLook/  L'extension Quick Look, embarquée dans Feuillet.app/Contents/PlugIns
Tests/FeuilletCoreTests
scripts/assemble.sh         Assemblage et signature de l'app, commun à build-app.sh et package.sh
Support/Localization/       Traduction anglaise (en.lproj) ; les clés sont les textes français du code source
```

L'extension Quick Look n'existe que dans l'app assemblée par les scripts : lancée depuis Xcode ou `swift run`, l'app n'en a pas. Après `--install`, si la barre d'espace montre encore le texte brut, `qlmanage -r` vide le cache de Quick Look.

## Performance

- L'éditeur ne met en page que ce qui est visible, et ne recolore que le paragraphe touché (ou le bloc de code qui le contient).
- Les stats et le plan se recalculent après une pause de 150 ms dans la frappe, pas à chaque touche.
- Titre, aperçu et stats de chaque feuille sont gardés en cache (`~/Library/Caches/fyi.alexis.feuillet`) : au lancement et à chaque rechargement, seuls les fichiers modifiés sont relus.

## Limites connues

- Les images locales d'un texte ne sont pas embarquées dans l'aperçu, ni dans les exports, ni dans Quick Look.
- Plusieurs feuilles sélectionnées affichent leur total, pas un éditeur continu.
- macOS seulement. Le cœur (`FeuilletCore`) est prêt à être réutilisé pour une version iPhone/iPad.

## Licence

Feuillet est un logiciel libre, distribué sous licence [GNU GPL v3](LICENSE) : tu peux l'utiliser, l'étudier, le modifier et le redistribuer, à condition que les versions modifiées restent sous la même licence, avec leur code source.
