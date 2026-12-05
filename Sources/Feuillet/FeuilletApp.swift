import SwiftUI
import AppKit
import FeuilletCore

@main
@MainActor
struct FeuilletApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        FileOpener.model = model
    }

    var body: some Scene {
        Window("Feuillet", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 520)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 760)
        .commands {
            FeuilletCommands(model: model)
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lancée hors d'un bundle (swift run, Xcode sur le package), l'app n'a pas d'icône de Dock par défaut.
        NSApp.setActivationPolicy(.regular)
        AppIconSwitcher.applyAtLaunch()
        AppAppearance.applyAtLaunch()
        _ = AppLanguage.atLaunch
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Fichiers ouverts depuis le Finder, ou déposés sur l'icône du Dock.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { FileOpener.open(urls) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { FileOpener.flushAll() }
    }
}

extension AppIcon {
    /// L'icône choisie dans les réglages (dessinée dans AppIconArt.swift).
    static var current: AppIcon {
        AppIcon(rawValue: UserDefaults.standard.string(forKey: Prefs.appIcon) ?? "") ?? standard
    }
}

/// Pose l'icône choisie sur l'app en cours.
@MainActor
enum AppIconSwitcher {
    /// Au lancement : l'icône choisie, dans la couleur d'accent.
    static func applyAtLaunch() {
        apply(AppIcon.current)
    }

    /// L'icône dans le Dock, teintée de la couleur d'accent. À rappeler quand l'une ou l'autre change.
    /// On ne touche qu'à l'icône de l'app en cours d'exécution : poser une icône sur le fichier de l'app
    /// modifierait son contenu et invaliderait sa signature. App fermée, le Dock et le Finder montrent donc
    /// l'icône d'origine.
    static func apply(_ choice: AppIcon) {
        let accent = UserDefaults.standard.string(forKey: Prefs.accent) ?? Accent.standard
        let isOriginal = choice == AppIcon.standard && accent == Accent.standard
        let isBundled = Bundle.main.bundleIdentifier != nil
        NSApp.applicationIconImage = (isBundled && isOriginal) ? nil : choice.image(accent: iconAccent(accent))
    }

    /// Nil pour le rouge par défaut : l'icône garde exactement ses couleurs d'origine.
    static func iconAccent(_ accent: String) -> UInt32? {
        accent == Accent.standard ? nil : Accent.rgb(accent)
    }
}

@MainActor
struct FeuilletCommands: Commands {
    let model: AppModel
    @AppStorage(Prefs.typewriter) private var typewriter = false
    @AppStorage(Prefs.focusParagraph) private var focusParagraph = false
    @AppStorage(Prefs.hideMarkup) private var hideMarkup = true
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage(Prefs.showSidebar) private var showSidebar = true
    @AppStorage(Prefs.appearance) private var appearance = AppAppearance.system.rawValue

    private var appearanceBinding: Binding<String> {
        Binding(
            get: { appearance },
            set: {
                AppAppearance.apply($0)
                appearance = $0
            }
        )
    }

    private func wrap(_ marker: String) {
        NotificationCenter.default.post(name: .feuilletWrapSelection, object: marker)
    }

    private func prefix(_ marker: String) {
        NotificationCenter.default.post(name: .feuilletPrefixLine, object: marker)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nouvelle feuille") { model.newSheet() }
                .keyboardShortcut("n")
            Button("Nouveau groupe…") { model.groupPrompt = .create(parent: nil) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .saveItem) {
            Button("Enregistrer une version…") {
                // Dans la fenêtre d'un fichier hors bibliothèque, ⌘S enregistre simplement le fichier.
                if FileOpener.saveKeyWindow() { return }
                if model.editingSheetID != nil { model.isVersionPromptPresented = true }
            }
            .keyboardShortcut("s")
            Button("Comparer les versions…") { model.compareLatest() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Exporter…") { model.requestExport() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .printItem) {
            Button("Aller à… (feuille, passage, commande)") { model.isPalettePresented.toggle() }
                .keyboardShortcut("p")
        }

        CommandMenu("Feuille") {
            Button("Scinder au curseur") { model.splitAtCaret() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Fusionner la sélection") { model.mergeSheets(model.selectedSheetIDs) }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Button("Coller à la suivante") { model.toggleGlue(model.selectedSheetIDs) }
                .keyboardShortcut("j", modifiers: [.command, .option])
            Button("Dupliquer") { model.duplicateSheets(model.selectedSheetIDs) }
                .keyboardShortcut("d")
            Button("Infos de la feuille") { model.showInfo() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Mettre à la corbeille") { model.deleteCommand() }
                .keyboardShortcut(.delete, modifiers: .command)
            Button("Feuille précédente") { model.openAdjacentSheet(-1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Feuille suivante") { model.openAdjacentSheet(1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Divider()
            Button("Afficher dans le Finder") {
                model.revealInFinder(model.selectedSheets.first?.url ?? model.currentGroup.url)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        CommandMenu("Format") {
            Button("Gras") { wrap("**") }.keyboardShortcut("b")
            Button("Italique") { wrap("*") }.keyboardShortcut("i")
            Button("Barré") { wrap("~~") }.keyboardShortcut("x", modifiers: [.command, .shift])
            Button("Code") { wrap("`") }.keyboardShortcut("c", modifiers: [.command, .option])
            Divider()
            Button("Surligner") { wrap("::") }.keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Commentaire au fil du texte") { wrap("++") }.keyboardShortcut("m", modifiers: [.command, .shift])
            Divider()
            Button("Titre 1") { prefix("# ") }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Titre 2") { prefix("## ") }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("Titre 3") { prefix("### ") }.keyboardShortcut("3", modifiers: [.command, .option])
            Divider()
            Button("Citation") { prefix("> ") }
            Button("Liste") { prefix("- ") }
            Button("Ligne de commentaire") { prefix("%% ") }
                .keyboardShortcut("/", modifiers: [.command])
        }

        CommandGroup(after: .sidebar) {
            Button("Agrandir le texte") { Zoom.apply(1) }
                .keyboardShortcut("+")
            Button("Réduire le texte") { Zoom.apply(-1) }
                .keyboardShortcut("-")
            Button("Taille réelle") { Zoom.apply(0) }
                .keyboardShortcut("0")
            Divider()
            Toggle("Barre latérale", isOn: $showSidebar)
                .keyboardShortcut("s", modifiers: [.command, .control])
            Toggle("Inspecteur", isOn: $showInspector)
                .keyboardShortcut("i", modifiers: [.command, .option])
            Toggle("Mode concentration", isOn: Binding(get: { model.isFocusMode }, set: { model.isFocusMode = $0 }))
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Toggle("Machine à écrire", isOn: $typewriter)
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Toggle("Paragraphe courant en avant", isOn: $focusParagraph)
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Toggle("Masquer le balisage", isOn: $hideMarkup)
                .keyboardShortcut("b", modifiers: [.command, .option])
            Picker("Apparence", selection: appearanceBinding) {
                ForEach(AppAppearance.allCases) { choice in
                    Text(choice.name).tag(choice.rawValue)
                }
            }
            Divider()
            Toggle("Flouter la fenêtre", isOn: Binding(get: { model.isBlurred }, set: { model.setBlurred($0) }))
                .keyboardShortcut("l")
            Button("Verrouiller Feuillet") { model.lock() }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Divider()
        }
    }
}
