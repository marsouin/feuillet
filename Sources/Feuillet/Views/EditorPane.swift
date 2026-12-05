import SwiftUI
import FeuilletCore

/// Les réglages de l'éditeur, lus dans les préférences et suivis en direct.
/// À déclarer comme propriété d'une vue : SwiftUI la met à jour quand un réglage change.
@MainActor
struct StoredEditorSettings: DynamicProperty {
    @AppStorage(Prefs.fontName) private var fontName = "system-serif"
    @AppStorage(Prefs.fontSize) private var fontSize = 17.0
    @AppStorage(Prefs.lineHeight) private var lineHeight = 1.5
    @AppStorage(Prefs.lineWidth) private var lineWidth = 680.0
    @AppStorage(Prefs.typewriter) private var typewriter = false
    @AppStorage(Prefs.focusParagraph) private var focusParagraph = false
    @AppStorage(Prefs.accent) private var accent = Accent.standard
    @AppStorage(Prefs.hideMarkup) private var hideMarkup = true
    @AppStorage(Prefs.zoom) private var zoom = 100.0

    var value: EditorSettings {
        EditorSettings(
            fontName: fontName,
            fontSize: fontSize * zoom / 100,
            lineHeight: lineHeight,
            lineWidth: lineWidth * zoom / 100,
            typewriter: typewriter,
            focusParagraph: focusParagraph,
            accent: accent,
            hideMarkup: hideMarkup
        )
    }
}

@MainActor
struct EditorPane: View {
    @Environment(AppModel.self) private var model
    private let stored = StoredEditorSettings()

    private var settings: EditorSettings { stored.value }

    var body: some View {
        if let sheet = model.editingSheet {
            VStack(spacing: 0) {
                MarkdownEditor(
                    text: model.text,
                    textRevision: model.textRevision,
                    sheetID: sheet.id,
                    initialCaret: model.caretLocation,
                    isBlurred: model.isBlurred,
                    takesFocus: model.editorTakesFocus,
                    settings: settings,
                    onTextChange: { model.textDidChange($0) },
                    onSelectionChange: { model.caretLocation = $0 }
                )
                .mask { EdgeFadeMask() }
                .overlay(alignment: .trailing) {
                    OutlineRail(headings: model.outline)
                        .padding(.trailing, 10)
                }
            }
            .overlay(alignment: .topTrailing) {
                if model.isFocusMode {
                    Button {
                        model.isFocusMode = false
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                    }
                    .buttonStyle(.borderless)
                    .padding(12)
                    .opacity(0.35)
                    .help("Quitter le mode concentration (⇧⌘F)")
                }
            }
        } else if model.selectedSheetIDs.count > 1 {
            MultiSelectionView()
        } else {
            ContentUnavailableView {
                Label("Aucune feuille sélectionnée", systemImage: "text.cursor")
            } description: {
                Text("Choisis une feuille dans la barre latérale, ou crée-en une avec ⌘N.")
            }
        }
    }
}

/// Plusieurs feuilles sélectionnées : le total, et ce qu'on peut en faire.
@MainActor
private struct MultiSelectionView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sheets = model.selectedSheets
        let total = sheets.reduce(TextStats.zero) { $0 + $1.stats }
        let allGlued = !sheets.isEmpty && sheets.allSatisfy(\.glued)

        VStack(spacing: 18) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text("\(sheets.count) feuilles")
                .font(.title2.weight(.semibold))
            Text("\(Fmt.words(total.words)) · \(Fmt.characters(total.characters)) · \(Fmt.feuillets(total.feuillets)) · \(Fmt.readingTime(total.readingTime))")
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Fusionner en une feuille") { model.mergeSheets(model.selectedSheetIDs) }
                Button(allGlued ? "Décoller" : "Coller à la suite") { model.toggleGlue(model.selectedSheetIDs) }
                Button("Exporter…") { model.requestExport() }
            }
            .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
