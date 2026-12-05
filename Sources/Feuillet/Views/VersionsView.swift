import SwiftUI
import FeuilletCore

@MainActor
struct VersionsPanel: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: SheetVersion?
    @State private var labelDraft = ""

    var body: some View {
        if model.editingSheet == nil {
            ContentUnavailableView {
                Label("Pas de feuille ouverte", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("L'historique s'affiche pour la feuille en cours d'édition.")
            }
        } else {
            VStack(spacing: 0) {
                HStack {
                    Button("Enregistrer une version…") { model.isVersionPromptPresented = true }
                    Spacer()
                    Button {
                        model.compareLatest()
                    } label: {
                        Label("Comparer des versions", systemImage: "arrow.left.arrow.right")
                    }
                    .labelStyle(.iconOnly)
                    .help("Comparer des versions (⇧⌘D)")
                    .disabled(model.versions.isEmpty)
                }
                .padding(12)

                Divider()

                if model.versions.isEmpty {
                    ContentUnavailableView {
                        Label("Aucune version", systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("Feuillet garde un instantané à intervalles réguliers pendant que tu écris.")
                    }
                } else {
                    List(model.versions) { version in
                        VersionRow(version: version, currentWords: model.liveStats.words)
                            .contentShape(Rectangle())
                            .onTapGesture { model.compare(version) }
                            .contextMenu {
                                Button("Comparer avec le texte actuel") { model.compare(version) }
                                if let previous = model.version(before: version) {
                                    Button("Comparer avec la version précédente") {
                                        model.compare(previous, with: version)
                                    }
                                }
                                Button("Restaurer") { model.restore(version) }
                                Button("Nommer…") {
                                    labelDraft = version.label ?? ""
                                    renaming = version
                                }
                                Divider()
                                Button("Supprimer", role: .destructive) { model.delete(version) }
                            }
                    }
                    .listStyle(.plain)
                }
            }
            .alert("Nommer la version", isPresented: renameBinding) {
                TextField("Nom", text: $labelDraft)
                Button("OK") {
                    if let version = renaming { model.rename(version, to: labelDraft) }
                    renaming = nil
                }
                Button("Annuler", role: .cancel) { renaming = nil }
            }
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )
    }
}

@MainActor
private struct VersionRow: View {
    let version: SheetVersion
    let currentWords: Int
    @AppStorage(Prefs.accent) private var accent = Accent.standard

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: version.isProtected ? "bookmark.fill" : "clock")
                .foregroundStyle(version.isProtected ? Accent.color(accent) : Color.secondary)
                .font(.caption)
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 2) {
                if let label = version.label {
                    Text(label)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                Text(version.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    .font(version.label == nil ? Font.callout : Font.caption)
                    .foregroundStyle(version.label == nil ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                Text("\(Fmt.words(version.words)) · \(Fmt.signed(currentWords - version.words)) depuis")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

/// Comparaison de deux états d'une feuille (deux versions, ou une version et le texte actuel),
/// au fil du texte ou côte à côte, avec restauration.
@MainActor
struct VersionCompareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("compareSideBySide") private var sideBySide = false
    @AppStorage("compareOnlyChanges") private var onlyChanges = false
    @AppStorage(Prefs.accent) private var accent = Accent.standard

    @State private var before: VersionSide
    @State private var after: VersionSide
    @State private var rows: [Row] = []
    /// Identifiants des lignes modifiées, dans l'ordre : sert à sauter de l'une à l'autre.
    @State private var changeIDs: [Int] = []
    @State private var summary = DiffSummary()
    @State private var textsAreEqual = true
    /// Rang, dans `changeIDs`, de la modification sur laquelle on s'est arrêté.
    @State private var focused: Int?

    private struct Row: Identifiable {
        let id: Int
        let item: DiffItem
    }

    init(request: VersionComparison) {
        _before = State(initialValue: request.before)
        _after = State(initialValue: request.after)
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(proxy)
                Divider()
                content
                Divider()
                footer
            }
        }
        .frame(minWidth: 760, idealWidth: 980, minHeight: 480, idealHeight: 680)
        .onAppear { recompute() }
        .onChange(of: before) { recompute() }
        .onChange(of: after) { recompute() }
        .onChange(of: onlyChanges) { recompute() }
    }

    // MARK: En-tête

    private func header(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                sidePicker("Avant", selection: $before)
                Button {
                    let previous = before
                    before = after
                    after = previous
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .buttonStyle(.borderless)
                .help("Inverser le sens de la comparaison")
                sidePicker("Après", selection: $after)

                Spacer(minLength: 12)

                Picker("Affichage", selection: $sideBySide) {
                    Text("Au fil du texte").tag(false)
                    Text("Côte à côte").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            HStack(spacing: 12) {
                summaryView
                Spacer(minLength: 12)
                Toggle("Modifications seulement", isOn: $onlyChanges)
                    .toggleStyle(.checkbox)
                HStack(spacing: 2) {
                    Button {
                        step(-1, proxy)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .keyboardShortcut(.upArrow, modifiers: [.command])
                    .help("Modification précédente (⌘↑)")

                    Button {
                        step(1, proxy)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .keyboardShortcut(.downArrow, modifiers: [.command])
                    .help("Modification suivante (⌘↓)")
                }
                .disabled(changeIDs.isEmpty)
            }
            .font(.callout)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sidePicker(_ title: LocalizedStringKey, selection: Binding<VersionSide>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .foregroundStyle(.secondary)
            Picker(title, selection: selection) {
                Text("Texte actuel").tag(VersionSide.current)
                Divider()
                ForEach(model.versions) { version in
                    Text(name(of: version)).tag(VersionSide.version(version.id))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 230)
        }
    }

    @ViewBuilder
    private var summaryView: some View {
        if summary.changedParagraphs == 0 {
            Text(textsAreEqual ? "Textes identiques" : "Seuls des sauts de ligne diffèrent")
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                Text("+\(summary.addedWords.formatted())")
                    .foregroundStyle(Color.green)
                Text("−\(summary.removedWords.formatted())")
                    .foregroundStyle(Color.red)
                Text(summary.changedParagraphs > 1
                     ? "mots · \(summary.changedParagraphs.formatted()) paragraphes modifiés"
                     : "mots · 1 paragraphe modifié")
                    .foregroundStyle(.secondary)
                if let focused {
                    Text("\(focused + 1) / \(changeIDs.count)")
                        .foregroundStyle(.tertiary)
                }
            }
            .monospacedDigit()
        }
    }

    // MARK: Texte

    @ViewBuilder
    private var content: some View {
        if summary.changedParagraphs == 0 {
            ContentUnavailableView {
                Label("Aucune différence", systemImage: "equal.circle")
            } description: {
                Text(emptyMessage)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            VStack(spacing: 0) {
                legend
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(rows) { row in
                            rowView(row)
                                .id(row.id)
                        }
                    }
                    .font(.system(.body, design: .serif))
                    .lineSpacing(4)
                    .frame(maxWidth: sideBySide ? 1100 : 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(24)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var emptyMessage: String {
        if before == after { return String(localized: "Choisis deux états différents à comparer.") }
        if textsAreEqual { return String(localized: "Ces deux états contiennent exactement le même texte.") }
        return String(localized: "Seuls des sauts de ligne diffèrent entre ces deux états.")
    }

    /// Sous l'en-tête : le nom des deux colonnes, ou le code couleur.
    @ViewBuilder
    private var legend: some View {
        if sideBySide {
            HStack(alignment: .firstTextBaseline, spacing: 28) {
                Text(name(of: before))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(name(of: after))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, 12)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        } else {
            Text("Surligné en vert : ajouté. Barré en rouge : supprimé.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row.item {
        case .unchanged(let count):
            HStack(spacing: 10) {
                separator
                Text(count > 1 ? "\(count.formatted()) paragraphes inchangés" : "1 paragraphe inchangé")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                separator
            }
            .padding(.vertical, 2)
        case .block(let block):
            Group {
                if sideBySide {
                    HStack(alignment: .top, spacing: 28) {
                        paragraph(block.oldTokens, dimmed: !block.isChange, strike: false)
                        paragraph(block.newTokens, dimmed: !block.isChange, strike: false)
                    }
                } else {
                    paragraph(block.tokens, dimmed: !block.isChange, strike: true)
                }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(barColor(changed: block.isChange, focused: isFocused(row.id)))
                    .frame(width: isFocused(row.id) ? 3 : 2)
            }
        }
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.2))
            .frame(height: 1)
    }

    private func paragraph(_ tokens: [DiffToken], dimmed: Bool, strike: Bool) -> some View {
        Text(attributed(tokens, strike: strike))
            .foregroundStyle(dimmed ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func attributed(_ tokens: [DiffToken], strike: Bool) -> AttributedString {
        var result = AttributedString()
        for token in tokens {
            var part = AttributedString(token.text)
            switch token.kind {
            case .same:
                break
            case .added:
                part.swiftUI.backgroundColor = Color.green.opacity(0.25)
            case .removed:
                part.swiftUI.backgroundColor = Color.red.opacity(0.18)
                if strike { part.swiftUI.strikethroughStyle = Text.LineStyle.single }
            }
            result.append(part)
        }
        return result
    }

    private func barColor(changed: Bool, focused: Bool) -> Color {
        if !changed { return Color.clear }
        return focused ? Accent.color(accent) : Color.secondary.opacity(0.3)
    }

    private func isFocused(_ id: Int) -> Bool {
        guard let focused, changeIDs.indices.contains(focused) else { return false }
        return changeIDs[focused] == id
    }

    // MARK: Pied

    private var footer: some View {
        HStack {
            Spacer()
            Button("Fermer") { dismiss() }
                .keyboardShortcut(.cancelAction)
            restoreControl
        }
        .padding(14)
    }

    @ViewBuilder
    private var restoreControl: some View {
        let candidates = restorable
        if candidates.count == 1, let only = candidates.first {
            Button("Restaurer cette version") { restore(only) }
        } else if candidates.count > 1 {
            Menu("Restaurer…") {
                ForEach(candidates) { version in
                    Button(name(of: version)) { restore(version) }
                }
            }
            .fixedSize()
        }
    }

    /// Les versions affichées, que l'on peut restaurer (le texte actuel n'en est pas une).
    private var restorable: [SheetVersion] {
        var result: [SheetVersion] = []
        for side in [before, after] {
            if let version = version(for: side), !result.contains(version) {
                result.append(version)
            }
        }
        return result
    }

    private func restore(_ version: SheetVersion) {
        model.restore(version)
        dismiss()
    }

    // MARK: Données

    private func version(for side: VersionSide) -> SheetVersion? {
        guard case .version(let id) = side else { return nil }
        return model.versions.first { $0.id == id }
    }

    private func text(for side: VersionSide) -> String {
        switch side {
        case .current:
            return model.text
        case .version:
            return version(for: side).map { model.text(of: $0) } ?? ""
        }
    }

    private func name(of side: VersionSide) -> String {
        switch side {
        case .current:
            return String(localized: "Texte actuel")
        case .version:
            return version(for: side).map { name(of: $0) } ?? String(localized: "Version supprimée")
        }
    }

    private func name(of version: SheetVersion) -> String {
        let date = version.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        if let label = version.label { return "\(label) · \(date)" }
        return date
    }

    private func recompute() {
        let oldText = text(for: before)
        let newText = text(for: after)
        let blocks = TextDiff.blocks(old: oldText, new: newText)
        let items = TextDiff.items(blocks, context: onlyChanges ? 1 : nil)
        let newRows = items.enumerated().map { Row(id: $0.offset, item: $0.element) }
        rows = newRows
        changeIDs = newRows.compactMap { row -> Int? in
            if case .block(let block) = row.item, block.isChange { return row.id }
            return nil
        }
        summary = TextDiff.summary(blocks)
        textsAreEqual = oldText == newText
        focused = nil
    }

    private func step(_ delta: Int, _ proxy: ScrollViewProxy) {
        let count = changeIDs.count
        guard count > 0 else { return }
        let next: Int
        if let focused, focused < count {
            next = (focused + delta + count) % count
        } else {
            next = delta > 0 ? 0 : count - 1
        }
        focused = next
        withAnimation(.easeInOut(duration: 0.2)) {
            proxy.scrollTo(changeIDs[next], anchor: .center)
        }
    }
}
