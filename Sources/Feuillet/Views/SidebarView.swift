import SwiftUI
import AppKit
import FeuilletCore

/// La barre latérale, comme dans Writer : la recherche (⌘P), puis groupes et feuilles en un seul arbre,
/// et la bibliothèque en pied. Un clic ouvre une feuille ; ⌘-clic et ⇧-clic en ajoutent d'autres du même
/// groupe. On glisse une feuille sur une autre pour la placer avant elle, ou sur un groupe pour l'y ranger.
/// Après un clic, le clavier va à l'arbre : ↑ et ↓ changent de feuille, ⌘⌫ met la sélection à la corbeille
/// (dans le texte, ⌘⌫ garde son sens : effacer jusqu'au début de la ligne).
@MainActor
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.accent) private var accent = Accent.standard
    @AppStorage(Prefs.showSidebar) private var showSidebar = true
    /// Groupes dépliés, gardés d'un lancement à l'autre.
    @AppStorage("expandedGroups") private var expandedStorage = ""
    private let contrast = Contrast()
    @State private var nameDraft = ""
    @State private var goalGroup: SheetGroup?
    @State private var groupToDelete: SheetGroup?
    @State private var hovered: UUID?
    @State private var dropTarget: UUID?
    @State private var lastClicked: UUID?
    @FocusState private var isTreeFocused: Bool
    @State private var isFooterHovered = false

    var body: some View {
        VStack(spacing: 0) {
            searchButton
            tree
            footer
        }
        .onAppear {
            if let id = model.editingSheetID, let group = model.root.parent(ofSheet: id) { reveal(group.id) }
        }
        .onChange(of: model.groupToReveal) {
            if let id = model.groupToReveal {
                reveal(id)
                model.groupToReveal = nil
            }
        }
        .onChange(of: model.groupPrompt?.id) {
            if case .rename(let group)? = model.groupPrompt {
                nameDraft = group.name
            } else {
                nameDraft = ""
            }
        }
        .alert(promptTitle, isPresented: promptBinding) {
            TextField("Nom du groupe", text: $nameDraft)
            Button("OK") { confirmPrompt() }
            Button("Annuler", role: .cancel) { model.groupPrompt = nil }
        }
        .confirmationDialog(
            "Supprimer « \(groupToDelete?.name ?? "") » ?",
            isPresented: deleteBinding,
            titleVisibility: .visible
        ) {
            Button("Mettre à la corbeille", role: .destructive) {
                if let group = groupToDelete { model.deleteGroup(group) }
                groupToDelete = nil
            }
            Button("Annuler", role: .cancel) { groupToDelete = nil }
        } message: {
            Text("Le groupe et ses \(groupToDelete?.allSheets.count ?? 0) feuilles partent dans la corbeille du Finder.")
        }
        .sheet(item: $goalGroup) { group in
            GoalEditor(title: String(localized: "Objectif pour « \(group.name) »"), initial: group.goal) { goal in
                model.setGoal(goal, forGroup: group)
            }
        }
    }

    // MARK: Haut et bas

    /// Ouvre la palette ⌘P : feuilles, passages et commandes.
    private var searchButton: some View {
        Button {
            model.isPalettePresented = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                Text("Rechercher")
                Spacer()
                Text("⌘P")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(contrast.fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .help("Feuilles, passages et commandes (⌘P)")
    }

    /// La bibliothèque elle-même : un bouton discret qui ouvre ce qu'on y fait hors de tout groupe.
    private var footer: some View {
        Menu {
            Button("Nouvelle feuille") { model.newSheet(in: model.root) }
            Button("Nouveau groupe…") { model.groupPrompt = .create(parent: nil) }
            Divider()
            Button("Objectif de la bibliothèque…") { goalGroup = model.root }
            Button("Afficher dans le Finder") { model.revealInFinder(model.root.url) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical")
                Text("Bibliothèque")
                Spacer()
                if let goal = model.root.goal {
                    ProgressRing(progress: goal.progress(for: model.root.totalStats), isMet: goal.isMet(by: model.root.totalStats), isCeiling: goal.mode == .atMost)
                        .frame(width: 13, height: 13)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(isFooterHovered ? contrast.fill : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { isFooterHovered = $0 }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .help("Bibliothèque : nouvelle feuille, nouveau groupe, objectif, dossier")
    }

    // MARK: Arbre

    private enum Row: Identifiable {
        case group(SheetGroup, depth: Int)
        case sheet(Sheet, depth: Int)

        var id: UUID {
            switch self {
            case .group(let group, _): return group.id
            case .sheet(let sheet, _): return sheet.id
            }
        }
    }

    /// Les lignes visibles : à chaque niveau, les sous-groupes (dépliés ou non), puis les feuilles.
    private var rows: [Row] {
        var out: [Row] = []
        let open = expanded
        func walk(_ group: SheetGroup, depth: Int) {
            for child in group.groups {
                out.append(.group(child, depth: depth))
                if open.contains(child.id) { walk(child, depth: depth + 1) }
            }
            for sheet in group.sheets {
                out.append(.sheet(sheet, depth: depth))
            }
        }
        walk(model.root, depth: 0)
        return out
    }

    private var tree: some View {
        let rows = rows
        return ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(rows) { row in
                    switch row {
                    case .group(let group, let depth): groupRow(group, depth: depth)
                    case .sheet(let sheet, let depth): sheetRow(sheet, depth: depth)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .focusable()
        .focused($isTreeFocused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) {
            model.openAdjacentSheet(-1, focusEditor: false)
            return .handled
        }
        .onKeyPress(.downArrow) {
            model.openAdjacentSheet(1, focusEditor: false)
            return .handled
        }
        .onChange(of: isTreeFocused) { model.isSidebarFocused = isTreeFocused }
        .overlay {
            if rows.isEmpty {
                Text("⌘N pour créer une feuille.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
        }
        .contextMenu {
            Button("Nouvelle feuille") { model.newSheet(in: model.root) }
            Button("Nouveau groupe…") { model.groupPrompt = .create(parent: nil) }
        }
    }

    private func groupRow(_ group: SheetGroup, depth: Int) -> some View {
        let isOpen = expanded.contains(group.id)
        return HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(.tertiary)
                .frame(width: 10)
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            Text(group.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let goal = group.goal {
                ProgressRing(progress: goal.progress(for: group.totalStats), isMet: goal.isMet(by: group.totalStats), isCeiling: goal.mode == .atMost)
                    .frame(width: 13, height: 13)
            }
        }
        .modifier(RowChrome(id: group.id, depth: depth, isSelected: false, isDropTarget: dropTarget == group.id, hovered: $hovered, accent: accent))
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.15)) { toggle(group.id) }
        }
        .dropDestination(for: String.self) { items, _ in
            model.dropSheets(Self.ids(in: items), into: group)
            return true
        } isTargeted: { targeted in
            dropTarget = targeted ? group.id : (dropTarget == group.id ? nil : dropTarget)
        }
        .contextMenu {
            Button("Nouvelle feuille ici") { model.newSheet(in: group) }
            Button("Nouveau sous-groupe…") { model.groupPrompt = .create(parent: group) }
            Divider()
            Button("Renommer…") { model.groupPrompt = .rename(group) }
            Button("Objectif…") { goalGroup = group }
            Button("Afficher dans le Finder") { model.revealInFinder(group.url) }
            Divider()
            Button("Supprimer…", role: .destructive) { groupToDelete = group }
        }
    }

    private func sheetRow(_ sheet: Sheet, depth: Int) -> some View {
        let isSelected = model.selectedSheetIDs.contains(sheet.id)
        return HStack(spacing: 6) {
            Color.clear.frame(width: 10)
            Image(systemName: "doc.text")
                .foregroundStyle(isSelected ? AnyShapeStyle(Accent.color(accent)) : AnyShapeStyle(.secondary))
            Text(sheet.title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if sheet.glued {
                Image(systemName: "link")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .help("Collée à la feuille suivante : pas de rupture à l'export")
            }
            if let goal = sheet.goal {
                ProgressRing(progress: goal.progress(for: sheet.stats), isMet: goal.isMet(by: sheet.stats), isCeiling: goal.mode == .atMost)
                    .frame(width: 13, height: 13)
            }
        }
        .modifier(RowChrome(id: sheet.id, depth: depth, isSelected: isSelected, isDropTarget: dropTarget == sheet.id, hovered: $hovered, accent: accent))
        .onTapGesture { click(sheet) }
        .draggable(dragPayload(for: sheet))
        .dropDestination(for: String.self) { items, _ in
            model.dropSheets(Self.ids(in: items), before: sheet.id)
            return true
        } isTargeted: { targeted in
            dropTarget = targeted ? sheet.id : (dropTarget == sheet.id ? nil : dropTarget)
        }
        .popover(isPresented: infoBinding(for: sheet.id), arrowEdge: .trailing) {
            SheetInfoView(sheet: sheet)
        }
        .contextMenu {
            SheetMenu(ids: model.selectedSheetIDs.contains(sheet.id) ? model.selectedSheetIDs : [sheet.id])
        }
    }

    // MARK: Sélection

    private func click(_ sheet: Sheet) {
        isTreeFocused = true
        let flags = NSEvent.modifierFlags
        let current = model.selectedSheetIDs
        if flags.contains(.command) {
            var next = current
            if next.contains(sheet.id) { next.remove(sheet.id) } else { next.insert(sheet.id) }
            model.selectSheets(next.isEmpty ? [sheet.id] : next, anchor: sheet.id)
        } else if flags.contains(.shift), let anchor = lastClicked ?? current.first,
                  let group = model.root.parent(ofSheet: sheet.id),
                  let from = group.sheets.firstIndex(where: { $0.id == anchor }),
                  let to = group.sheets.firstIndex(where: { $0.id == sheet.id }) {
            let range = group.sheets[min(from, to)...max(from, to)].map(\.id)
            model.selectSheets(Set(range), anchor: sheet.id)
            return // l'ancre d'une plage reste la même
        } else {
            model.selectSheets([sheet.id], anchor: sheet.id)
        }
        lastClicked = sheet.id
    }

    /// On emporte toute la sélection si on saisit une feuille sélectionnée, sinon cette feuille seule.
    private func dragPayload(for sheet: Sheet) -> String {
        let selection = model.selectedSheetIDs
        let ids = selection.contains(sheet.id)
            ? (model.root.parent(ofSheet: sheet.id)?.sheets.map(\.id).filter { selection.contains($0) } ?? [sheet.id])
            : [sheet.id]
        return ids.map(\.uuidString).joined(separator: ",")
    }

    private static func ids(in items: [String]) -> [UUID] {
        items.flatMap { $0.split(separator: ",") }.compactMap { UUID(uuidString: String($0)) }
    }

    private func infoBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { model.infoSheetID == id },
            set: { if !$0, model.infoSheetID == id { model.infoSheetID = nil } }
        )
    }

    // MARK: Groupes dépliés

    private var expanded: Set<UUID> {
        Set(expandedStorage.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    private func setExpanded(_ ids: Set<UUID>) {
        expandedStorage = ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    private func toggle(_ id: UUID) {
        var ids = expanded
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        setExpanded(ids)
    }

    /// Déplie un groupe et tous ses parents.
    private func reveal(_ id: UUID) {
        func path(in group: SheetGroup) -> [UUID]? {
            if group.id == id { return [group.id] }
            for child in group.groups {
                if let rest = path(in: child) { return [group.id] + rest }
            }
            return nil
        }
        guard let ids = path(in: model.root) else { return }
        setExpanded(expanded.union(ids.filter { $0 != LibraryStore.rootID }))
    }

    // MARK: Nouveau groupe, renommage

    private var promptTitle: String {
        switch model.groupPrompt {
        case .rename: return String(localized: "Renommer le groupe")
        case .create(let parent?): return String(localized: "Nouveau groupe dans « \(parent.name) »")
        default: return String(localized: "Nouveau groupe")
        }
    }

    private var promptBinding: Binding<Bool> {
        Binding(
            get: { model.groupPrompt != nil },
            set: { if !$0 { model.groupPrompt = nil } }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { groupToDelete != nil },
            set: { if !$0 { groupToDelete = nil } }
        )
    }

    private func confirmPrompt() {
        switch model.groupPrompt {
        case .create(let parent)?:
            model.newGroup(named: nameDraft, in: parent)
            if let parent { reveal(parent.id) }
        case .rename(let group)?:
            model.renameGroup(group, to: nameDraft)
        case nil:
            break
        }
        model.groupPrompt = nil
        nameDraft = ""
    }
}

/// Le bouton qui masque ou rouvre la barre latérale (⌃⌘S).
struct SidebarToggle: View {
    @AppStorage(Prefs.showSidebar) private var showSidebar = true

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showSidebar.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(showSidebar ? "Masquer la barre latérale (⌃⌘S)" : "Afficher la barre latérale (⌃⌘S)")
    }
}

/// L'habillage d'une ligne de l'arbre : retrait, hauteur, survol, sélection et cible de dépôt.
private struct RowChrome: ViewModifier {
    let id: UUID
    let depth: Int
    let isSelected: Bool
    let isDropTarget: Bool
    @Binding var hovered: UUID?
    let accent: String
    private let contrast = Contrast()

    func body(content: Content) -> some View {
        content
            .font(.body)
            .padding(.leading, 6 + CGFloat(depth) * 14)
            .padding(.trailing, 8)
            .frame(height: 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? contrast.selection(accent) : (isDropTarget || hovered == id ? contrast.fill : .clear))
            )
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = id } else if hovered == id { hovered = nil }
            }
    }
}

/// Menu contextuel d'une ou plusieurs feuilles.
@MainActor
private struct SheetMenu: View {
    @Environment(AppModel.self) private var model
    let ids: Set<UUID>

    var body: some View {
        let sheets = model.sheets(for: ids)
        let allGlued = !sheets.isEmpty && sheets.allSatisfy(\.glued)
        let here = sheets.first.flatMap { model.root.parent(ofSheet: $0.id) }

        Button(allGlued ? "Décoller de la suivante" : "Coller à la suivante") {
            model.toggleGlue(ids)
        }
        if ids.count > 1 {
            Button("Fusionner en une feuille") { model.mergeSheets(ids) }
        }
        Button("Dupliquer") { model.duplicateSheets(ids) }
        Menu("Déplacer vers") {
            ForEach(model.root.flattened().filter { $0.group.id != here?.id }, id: \.group.id) { entry in
                Button(String(repeating: "    ", count: entry.depth) + entry.group.name) {
                    model.dropSheets(sheets.map(\.id), into: entry.group)
                }
            }
        }
        if ids.count == 1, let id = ids.first {
            Button("Infos de la feuille") { model.showInfo(for: id) }
        }
        Divider()
        Button("Exporter…") {
            if let first = sheets.first { model.selectSheets(ids, anchor: first.id) }
            model.requestExport()
        }
        if let first = sheets.first {
            Button("Afficher dans le Finder") { model.revealInFinder(first.url) }
        }
        Divider()
        Button("Mettre à la corbeille", role: .destructive) { model.deleteSheets(ids) }
    }
}

/// Infos d'une feuille (⇧⌘I) : chiffres, dates, objectif et fichier.
@MainActor
struct SheetInfoView: View {
    @Environment(AppModel.self) private var model
    let sheet: Sheet

    var body: some View {
        // La feuille ouverte : ses chiffres en direct plutôt que ceux du dernier enregistrement.
        let stats = model.editingSheetID == sheet.id ? model.liveStats : sheet.stats
        VStack(alignment: .leading, spacing: 12) {
            Text(sheet.title)
                .font(.headline)
                .lineLimit(2)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                row("Mots", stats.words.formatted())
                row("Signes", stats.characters.formatted())
                row("Sans espaces", stats.charactersNoSpaces.formatted())
                row("Feuillets", Fmt.feuillets(stats.feuillets))
                row("Phrases", stats.sentences.formatted())
                row("Paragraphes", stats.paragraphs.formatted())
                row("Lecture", Fmt.readingTime(stats.readingTime))
                Divider().gridCellUnsizedAxes(.horizontal)
                row("Modifiée", sheet.modified.formatted(date: .long, time: .shortened))
                if let goal = sheet.goal {
                    row("Objectif", Fmt.goalSummary(goal))
                    row("Progression", "\(goal.value(in: stats).formatted()) / \(goal.target.formatted())")
                }
                if sheet.glued {
                    row("Export", String(localized: "Collée à la suivante"))
                }
                row("Fichier", sheet.url.lastPathComponent)
            }
            .font(.callout)
            Button("Afficher dans le Finder") { model.revealInFinder(sheet.url) }
                .controlSize(.small)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .monospacedDigit()
                .textSelection(.enabled)
        }
    }
}
