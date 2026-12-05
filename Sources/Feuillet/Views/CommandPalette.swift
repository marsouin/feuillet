import SwiftUI
import FeuilletCore

/// Palette ⌘P : chercher une feuille ou un groupe par son nom (correspondance floue), un passage dans
/// tous les textes, ou lancer une commande. Flèches pour choisir, Entrée pour ouvrir, Échap pour fermer.
@MainActor
struct CommandPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @AppStorage(Prefs.accent) private var accent = Accent.standard
    @State private var query = ""
    @State private var selection = 0
    @State private var passages: [PaletteResult] = []
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        let results = rankedResults + passages
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Feuille, passage ou commande", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFieldFocused)
                    .onSubmit { activate(results, at: selection) }
                    .onKeyPress(.downArrow) {
                        selection = min(selection + 1, max(0, results.count - 1))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        selection = max(selection - 1, 0)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if !results.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                                if index == rankedResults.count, !passages.isEmpty {
                                    sectionTitle(String(localized: "Dans le texte"))
                                }
                                row(result, isSelected: index == selection)
                                    .id(result.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { activate(results, at: index) }
                                    .onHover { if $0 { selection = index } }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 400)
                    .onChange(of: selection) {
                        if results.indices.contains(selection) { proxy.scrollTo(results[selection].id) }
                    }
                }
            } else if !query.isEmpty {
                Divider()
                Text("Rien ne correspond.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(18)
            }
        }
        .frame(width: 620)
        .background(Theme.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
        .tint(Accent.tint(accent))
        .onAppear {
            model.flush() // la recherche lit les fichiers : la feuille ouverte doit être à jour
            isFieldFocused = true
        }
        .onChange(of: query) { selection = 0 }
        .task(id: query) { await searchPassages() }
    }

    // MARK: Résultats

    /// Feuilles, groupes et commandes : récents et commandes sans requête, sinon par pertinence.
    private var rankedResults: [PaletteResult] {
        let sheets = model.allSheets
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            let recent = sheets.sorted { $0.sheet.modified > $1.sheet.modified }.prefix(6)
                .map { PaletteResult.sheet($0.sheet, path: $0.path) }
            return recent + commands.map(PaletteResult.command)
        }
        var scored: [(score: Int, result: PaletteResult)] = []
        for (sheet, path) in sheets {
            if let score = Search.fuzzyScore(query, in: sheet.title) { scored.append((score + 5, .sheet(sheet, path: path))) }
        }
        for (group, path) in model.allGroups {
            if let score = Search.fuzzyScore(query, in: group.name) { scored.append((score, .group(group, path: path))) }
        }
        for command in commands {
            if let score = Search.fuzzyScore(query, in: command.name) { scored.append((score, .command(command))) }
        }
        return scored.sorted { $0.score > $1.score }.prefix(12).map(\.result)
    }

    /// Cherche la requête dans le texte de toutes les feuilles, hors du fil principal.
    private func searchPassages() async {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard needle.count >= 2 else {
            passages = []
            return
        }
        try? await Task.sleep(nanoseconds: 150_000_000) // on attend une pause dans la frappe
        guard !Task.isCancelled else { return }
        let sheets = model.allSheets
        let targets = sheets.map { (id: $0.sheet.id, url: $0.sheet.url) }
        let found = await Task.detached(priority: .userInitiated) { () -> [(UUID, Search.Passage)] in
            var found: [(UUID, Search.Passage)] = []
            for target in targets {
                if Task.isCancelled || found.count >= 30 { break }
                guard let data = try? Data(contentsOf: target.url) else { continue }
                let text = String(decoding: data, as: UTF8.self)
                for passage in Search.passages(of: needle, in: text, limit: 2) {
                    found.append((target.id, passage))
                }
            }
            return found
        }.value
        guard !Task.isCancelled else { return }
        let byID = Dictionary(sheets.map { ($0.sheet.id, $0) }, uniquingKeysWith: { first, _ in first })
        passages = found.compactMap { id, passage in
            byID[id].map { PaletteResult.passage($0.sheet, path: $0.path, passage: passage) }
        }
    }

    private func activate(_ results: [PaletteResult], at index: Int) {
        guard results.indices.contains(index) else { return }
        let result = results[index]
        close()
        // Après la fermeture : les fenêtres et alertes que lance l'action s'affichent proprement.
        DispatchQueue.main.async {
            switch result {
            case .sheet(let sheet, _):
                model.open(sheetID: sheet.id)
            case .group(let group, _):
                model.revealGroup(group.id)
            case .command(let command):
                command.run()
            case .passage(let sheet, _, let passage):
                model.open(sheetID: sheet.id, at: passage.location)
            }
        }
    }

    private func close() {
        model.isPalettePresented = false
    }

    // MARK: Commandes

    private var commands: [PaletteCommand] {
        [
            PaletteCommand(name: String(localized: "Nouvelle feuille"), shortcut: "⌘N", symbol: "square.and.pencil") { model.newSheet() },
            PaletteCommand(name: String(localized: "Nouveau groupe…"), shortcut: "⇧⌘N", symbol: "folder.badge.plus") { model.groupPrompt = .create(parent: nil) },
            PaletteCommand(name: String(localized: "Enregistrer une version…"), shortcut: "⌘S", symbol: "clock.badge.checkmark") {
                if model.editingSheetID != nil { model.isVersionPromptPresented = true }
            },
            PaletteCommand(name: String(localized: "Comparer les versions…"), shortcut: "⇧⌘D", symbol: "arrow.left.arrow.right") { model.compareLatest() },
            PaletteCommand(name: String(localized: "Exporter…"), shortcut: "⇧⌘E", symbol: "square.and.arrow.up") { model.requestExport() },
            PaletteCommand(name: String(localized: "Mode concentration"), shortcut: "⇧⌘F", symbol: "arrow.up.left.and.arrow.down.right") { model.isFocusMode.toggle() },
            PaletteCommand(name: String(localized: "Machine à écrire"), shortcut: "⇧⌘T", symbol: "text.aligncenter") { Self.toggle(Prefs.typewriter) },
            PaletteCommand(name: String(localized: "Paragraphe courant en avant"), shortcut: "⇧⌘P", symbol: "text.line.first.and.arrowtriangle.forward") { Self.toggle(Prefs.focusParagraph) },
            PaletteCommand(name: String(localized: "Masquer le balisage"), shortcut: "⌥⌘B", symbol: "number") { Self.toggle(Prefs.hideMarkup) },
            PaletteCommand(name: String(localized: "Agrandir le texte"), shortcut: "⌘+", symbol: "plus.magnifyingglass") { Zoom.apply(1) },
            PaletteCommand(name: String(localized: "Réduire le texte"), shortcut: "⌘-", symbol: "minus.magnifyingglass") { Zoom.apply(-1) },
            PaletteCommand(name: String(localized: "Taille réelle"), shortcut: "⌘0", symbol: "1.magnifyingglass") { Zoom.apply(0) },
            PaletteCommand(name: String(localized: "Infos de la feuille"), shortcut: "⇧⌘I", symbol: "info.circle") { model.showInfo() },
            PaletteCommand(name: String(localized: "Barre latérale"), shortcut: "⌃⌘S", symbol: "sidebar.left") { Self.toggle(Prefs.showSidebar) },
            PaletteCommand(name: String(localized: "Inspecteur"), shortcut: "⌥⌘I", symbol: "sidebar.trailing") { Self.toggle("showInspector") },
            PaletteCommand(name: String(localized: "Feuille précédente"), shortcut: "⌥⌘↑", symbol: "chevron.up") { model.openAdjacentSheet(-1) },
            PaletteCommand(name: String(localized: "Feuille suivante"), shortcut: "⌥⌘↓", symbol: "chevron.down") { model.openAdjacentSheet(1) },
            PaletteCommand(name: String(localized: "Afficher dans le Finder"), shortcut: "⇧⌘R", symbol: "folder") {
                model.revealInFinder(model.selectedSheets.first?.url ?? model.currentGroup.url)
            },
            PaletteCommand(name: String(localized: "Flouter la fenêtre"), shortcut: "⌘L", symbol: "eye.slash") { model.toggleBlur() },
            PaletteCommand(name: String(localized: "Verrouiller Feuillet"), shortcut: "⌥⌘L", symbol: "lock") { model.lock() },
            PaletteCommand(name: String(localized: "Réglages…"), shortcut: "⌘,", symbol: "gearshape") { openSettings() },
        ]
    }

    private static func toggle(_ key: String) {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: key), forKey: key)
    }

    // MARK: Lignes

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    private func row(_ result: PaletteResult, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: result.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(result.title)
                    .lineLimit(1)
                if let subtitle = result.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if case .command(let command) = result, !command.shortcut.isEmpty {
                Text(command.shortcut)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : .clear)
        )
    }
}

struct PaletteCommand {
    let name: String
    let shortcut: String
    let symbol: String
    let run: @MainActor () -> Void
}

enum PaletteResult: Identifiable {
    case sheet(Sheet, path: String)
    case group(SheetGroup, path: String)
    case command(PaletteCommand)
    case passage(Sheet, path: String, passage: Search.Passage)

    var id: String {
        switch self {
        case .sheet(let sheet, _): return "feuille-\(sheet.id)"
        case .group(let group, _): return "groupe-\(group.id)"
        case .command(let command): return "commande-\(command.name)"
        case .passage(let sheet, _, let passage): return "passage-\(sheet.id)-\(passage.location)"
        }
    }

    var title: String {
        switch self {
        case .sheet(let sheet, _): return sheet.title
        case .group(let group, _): return group.name
        case .command(let command): return command.name
        case .passage(_, _, let passage): return passage.snippet
        }
    }

    var subtitle: String? {
        switch self {
        case .sheet(_, let path): return path.isEmpty ? String(localized: "Bibliothèque") : path
        case .group(_, let path): return path
        case .command: return nil
        case .passage(let sheet, let path, _): return path.isEmpty ? sheet.title : path + " › " + sheet.title
        }
    }

    var symbol: String {
        switch self {
        case .sheet: return "doc.text"
        case .group: return "folder"
        case .command(let command): return command.symbol
        case .passage: return "text.magnifyingglass"
        }
    }
}
