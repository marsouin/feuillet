# Feuillet

A writing app for macOS in the spirit of Ulysses, built in native SwiftUI.
Your texts stay plain Markdown files in a folder.

[Version française](README.fr.md)

**Download**: the latest version, signed and notarized, is in [Releases](https://github.com/marsouin/feuillet/releases/latest) (DMG, macOS 14 or later, Apple Silicon and Intel).

## Run

You need Xcode 16 or later (macOS 14 minimum).

```bash
git clone https://github.com/marsouin/feuillet.git
cd feuillet
bash scripts/build-app.sh --open      # builds build/Feuillet.app and launches it
bash scripts/build-app.sh --install   # same, then copies it to /Applications
```

For development: `open Package.swift` opens the project in Xcode (scheme **Feuillet**, ⌘R).

```bash
swift test    # core tests (storage, versions, stats, export)
```

## Distribute

```bash
bash scripts/package.sh    # build/Feuillet-<version>.dmg, universal app, ad hoc signature
```

For the app to open without a warning on other Macs, it must be signed with a Developer ID certificate and notarized by Apple (paid Apple Developer account). The script does this if you give it `SIGN_ID` and `NOTARY_PROFILE`: see its header.

## What the app does

| | |
|---|---|
| **Library** | Two columns, like [Writer](https://writer.computer): the sidebar shows groups and sheets in a single tree (⌃⌘S to hide it, drag its edge to widen it), and the text takes the rest. Groups and subgroups; drop a sheet on another to place it before that one, or on a group to move it there; ⌘-click and ⇧-click select several sheets in a group; ⌥⌘↑ and ⌥⌘↓ go to the previous or next sheet. Duplicate, merge several sheets, split at the cursor. "Glue to next" joins two sheets with no chapter break on export. |
| **Editor** | Markdown whose markup fades (light gray), headings and emphasis rendered live, centered column, adjustable font, size, line spacing and width, any accent color (the icon's red by default, custom picker), three app icons tinted with the accent color in the Dock, light or dark appearance, pure white background in light mode, translucency over the blurred desktop like Writer (strong for the sidebar, lighter for the text), adjustable contrast for lines, hover and selection, text zoom (⌘+, ⌘-, ⌘0), discreet heading outline in the margin (hover to read, click to jump), Focus mode (⇧⌘F), window blur when someone walks by (⌘L), markup hidden outside the current paragraph (⌥⌘B, on by default), Typewriter mode (⇧⌘T), current paragraph highlighted (⇧⌘P), automatic list continuation. The interface is available in English and French, chosen in Settings › Appearance › Language (System, English, Français). |
| **Sheet info** | ⇧⌘I (or right-click): words, characters, pages, reading time, dates, goal and file, in a popover on the sheet's row. The sidebar itself shows only titles. |
| **⌘P palette** | A sheet or group by name (fuzzy search, ignoring accents), a passage in the text of the whole library, or any command. Arrow keys, Return, Escape. It replaces the toolbar; a "Search" field at the top of the sidebar also opens it. |
| **Goals and stats** | Goals per sheet and per group (at least / at most, words or characters, deadline with a daily pace). Words, characters, pages (1,500 characters), reading time. Log of words written per day over 14 days. |
| **Versions** | Automatic snapshot every 5 minutes of writing (adjustable), named versions with ⌘S, word-by-word comparison (⇧⌘D) between two versions or with the current text, inline or side by side, with unchanged paragraphs collapsed, restore. Older history is thinned out automatically; named versions are kept. |
| **Backup** | Full copy of the library once a day, to iCloud Drive (folder "Feuillet Backups") or a folder of your choice: zip archive, or AES-256 encrypted disk image with a passphrase (opens with a double-click, even without Feuillet). Restores into a new folder, without touching the current library. |
| **Lock** | Optional: Touch ID or the Mac's password at launch and after a delay in the background. Hides the window; does not encrypt the files. |
| **Export** | Paginated PDF (A4, A5, Letter), ePub 3, HTML, Word, RTF, Markdown. Three themes: Novel, Modern, Manuscript. Title page, French-style non-breaking spaces. Live preview. |
| **External changes** | The library is watched: a file added, renamed or changed by another app (or by iCloud from another device) shows up right away, and the open sheet reloads if you haven't changed it. Otherwise, Feuillet asks which version to keep; the other one stays in the history. |
| **Mac files** | Feuillet can be the default app for Markdown files (Settings › Library). A file from the library opens in the main window; any other file opens in its own window and is saved in place (no versions or goals), with an alert if another app changed it in the meantime. In the Finder, the space bar shows `.md` files formatted (Quick Look extension, in the system font), without the YAML front matter or comments. |

Annotate without cluttering the text:

- `::passage::` highlights (⇧⌘H). On export, highlights are kept or removed, as you choose.
- `++note++` adds an inline comment (⇧⌘M), never exported.
- A line starting with `%%` is a private note (⌘/), never exported.

## Where my texts live

By default in `~/Documents/Feuillet` (change it in Settings › Library; an iCloud Drive folder works).

```
Feuillet/
  .feuillet/              versions (per sheet) and writing log
  .feuillet.json          order, goals and identifiers for the folder
  A sheet.md
  Novel/
    .feuillet.json
    Chapter 1.md
```

- A group is a folder, a sheet is a `.md` file. The file is named after the sheet's title (its first line).
- Any `.md` file dropped in the folder appears in the app: to move from Ulysses, export your library as Markdown and copy it here.
- The hidden files only hold the order, goals and history. Deleting them does not touch the texts.
- Deleting a sheet or group moves it to the Finder's Trash.

## Code

```
Sources/FeuilletCore/       Pure Foundation, tested: model, storage, versions, diff, stats, Markdown rendering (cmark-gfm), HTML/ePub
Sources/Feuillet/           The app: SwiftUI plus an NSTextView (TextKit 1) for the editor
Sources/FeuilletQuickLook/  The Quick Look extension, embedded in Feuillet.app/Contents/PlugIns
Tests/FeuilletCoreTests
scripts/assemble.sh         App assembly and signing, shared by build-app.sh and package.sh
Support/Localization/       English translation (en.lproj); the keys are the French strings of the source code
```

The Quick Look extension only exists in the app assembled by the scripts: launched from Xcode or `swift run`, the app doesn't have it. After `--install`, if the space bar still shows raw text, `qlmanage -r` clears the Quick Look cache.

## Performance

- The editor only lays out what is visible, and only recolors the edited paragraph (or the code block that contains it).
- Stats and the outline are recomputed after a 150 ms pause in typing, not on every keystroke.
- Each sheet's title, preview and stats are cached (`~/Library/Caches/fyi.alexis.feuillet`): at launch and on each reload, only changed files are read again.

## Known limitations

- Local images in a text are not embedded in the preview, the exports or Quick Look.
- Several selected sheets show their total, not a continuous editor.
- macOS only. The core (`FeuilletCore`) is ready to be reused for an iPhone/iPad version.

## License

Feuillet is free software, distributed under the [GNU GPL v3](LICENSE) license: you can use, study, modify and redistribute it, provided that modified versions stay under the same license, with their source code.
