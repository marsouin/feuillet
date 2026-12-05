import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FeuilletCore

// Fichiers Markdown ouverts depuis le Finder (double-clic, « Ouvrir avec », dépôt sur l'icône du Dock).
// Un fichier de la bibliothèque s'ouvre dans la fenêtre principale ; les autres s'ouvrent chacun
// dans leur propre fenêtre et sont enregistrés à leur place, sans versions ni objectifs.

/// Aiguille les fichiers ouverts depuis le Finder et tient la liste des fenêtres de fichiers isolés.
@MainActor
enum FileOpener {
    /// Posé au lancement par FeuilletApp.
    static var model: AppModel?
    /// Ouvre (ou ramène au premier plan) la fenêtre principale. Posé par ContentView.
    static var openMainWindow: (() -> Void)?

    private static var controllers: [String: LooseWindowController] = [:]

    static func open(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            open(url)
        }
    }

    private static func open(_ url: URL) {
        if let model, model.isInLibrary(url), model.reveal(url) {
            openMainWindow?()
            NSApp.activate()
            return
        }
        openLoose(url)
    }

    private static func key(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func openLoose(_ url: URL) {
        let key = key(for: url)
        if let existing = controllers[key] {
            existing.showWindow(nil)
            return
        }
        let document: LooseDocument
        do {
            document = try LooseDocument(url: url)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let controller = LooseWindowController(document: document) { controllers[key] = nil }
        // Chaque nouvelle fenêtre se décale un peu de la précédente.
        if let last = controllers.values.compactMap(\.window).last, let window = controller.window {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        }
        controllers[key] = controller
        controller.showWindow(nil)
        NSApp.activate()
    }

    /// ⌘S dans la fenêtre d'un fichier isolé : l'enregistre tout de suite. Faux si la fenêtre active n'en est pas une.
    static func saveKeyWindow() -> Bool {
        guard let controller = controllers.values.first(where: { $0.window?.isKeyWindow == true }) else { return false }
        controller.looseDocument.flush()
        return true
    }

    static func flushAll() {
        for controller in controllers.values {
            controller.looseDocument.flush()
        }
    }
}

/// Un fichier Markdown hors de la bibliothèque, édité à sa place.
@MainActor
@Observable
final class LooseDocument {
    enum LoadError: LocalizedError {
        case notUTF8(String)

        var errorDescription: String? {
            switch self {
            case .notUTF8(let name):
                return String(localized: "« \(name) » n'est pas un texte UTF-8 : Feuillet ne l'ouvre pas, pour ne pas l'abîmer en l'enregistrant.")
            }
        }
    }

    let id = UUID()
    let url: URL
    /// Texte à jour à chaque frappe, non observé (voir `AppModel.text`) ; l'éditeur suit `revision`.
    @ObservationIgnored private(set) var text = ""
    private(set) var revision = 0
    private(set) var stats = TextStats.zero
    private(set) var outline: [Heading] = []
    /// Le fichier a changé sur le disque depuis qu'on l'a lu : on attend la décision de l'utilisateur.
    var hasConflict = false
    var errorMessage: String?

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    /// Date de modification du fichier après notre dernière lecture ou écriture.
    @ObservationIgnored private var knownModification: Date?

    init(url: URL) throws {
        self.url = url
        try load()
    }

    private func load() throws {
        let data = try Data(contentsOf: url)
        guard let decoded = String(data: data, encoding: .utf8) else { throw LoadError.notUTF8(url.lastPathComponent) }
        statsTask?.cancel()
        text = decoded
        stats = TextStats(text: decoded)
        outline = MarkdownHighlighter.headings(in: decoded)
        revision += 1
        dirty = false
        knownModification = diskModification()
    }

    /// Au retour dans la fenêtre : si une autre app a modifié le fichier, on le recharge,
    /// ou on demande quoi faire s'il y a des changements non enregistrés ici.
    func checkDisk() {
        guard !hasConflict, let known = knownModification, let current = diskModification(), current > known else { return }
        if dirty {
            hasConflict = true
        } else {
            reloadFromDisk()
        }
    }

    private func diskModification() -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    func textDidChange(_ newText: String) {
        text = newText
        dirty = true
        statsTask?.cancel()
        statsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            self.stats = TextStats(text: self.text)
            self.outline = MarkdownHighlighter.headings(in: self.text)
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Écrit le texte sur le disque s'il a changé, sauf si une autre app a modifié le fichier entre-temps.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard dirty, !hasConflict else { return }
        if let known = knownModification, let current = diskModification(), current > known {
            hasConflict = true
            return
        }
        write()
    }

    /// Conflit : on garde le texte de l'éditeur et on écrase la version du disque.
    func keepMine() {
        hasConflict = false
        write()
    }

    /// Conflit : on reprend la version du disque.
    func reloadFromDisk() {
        hasConflict = false
        do {
            try load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func write() {
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            dirty = false
            knownModification = diskModification()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Fenêtre d'un fichier isolé.
@MainActor
final class LooseWindowController: NSWindowController, NSWindowDelegate {
    // `document` est déjà une propriété de NSWindowController (pour NSDocument).
    let looseDocument: LooseDocument
    private let onClose: () -> Void

    init(document: LooseDocument, onClose: @escaping () -> Void) {
        self.looseDocument = document
        self.onClose = onClose
        let hosting = NSHostingController(rootView: LooseEditorView(document: document))
        // La fenêtre garde la taille qu'on lui donne, au lieu de suivre celle du contenu.
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = document.url.lastPathComponent
        window.representedURL = document.url
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 760, height: 820))
        window.minSize = NSSize(width: 420, height: 320)
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) n'est pas utilisé")
    }

    func windowDidBecomeKey(_ notification: Notification) {
        looseDocument.checkDisk()
    }

    func windowWillClose(_ notification: Notification) {
        looseDocument.flush()
        onClose()
    }
}

@MainActor
struct LooseEditorView: View {
    @Bindable var document: LooseDocument
    private let stored = StoredEditorSettings()
    @AppStorage(Prefs.accent) private var accent = Accent.standard
    private let windowBackground = WindowBackground()

    var body: some View {
        VStack(spacing: 0) {
            MarkdownEditor(
                text: document.text,
                textRevision: document.revision,
                sheetID: document.id,
                settings: stored.value,
                onTextChange: { document.textDidChange($0) },
                onSelectionChange: { _ in }
            )
            .mask { EdgeFadeMask() }
            .overlay(alignment: .trailing) {
                OutlineRail(headings: document.outline)
                    .padding(.trailing, 10)
            }
        }
        .contentBackground(windowBackground)
        .translucentWindow()
        .tint(Accent.tint(accent))
        .alert("Le fichier a changé sur le disque", isPresented: $document.hasConflict) {
            Button("Recharger") { document.reloadFromDisk() }
            Button("Garder ma version") { document.keepMine() }
        } message: {
            Text("Une autre app a modifié « \(document.url.lastPathComponent) » pendant que tu l'éditais. Tes dernières modifications ne sont pas encore enregistrées.")
        }
        .alert(
            "Enregistrement impossible",
            isPresented: Binding(get: { document.errorMessage != nil }, set: { if !$0 { document.errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(document.errorMessage ?? "")
        }
    }
}

/// Feuillet comme app par défaut des fichiers Markdown.
@MainActor
enum DefaultMarkdownApp {
    static let type = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)

    /// Hors d'un bundle (Xcode, `swift run`), il n'y a pas d'app à désigner.
    static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static var isFeuillet: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: type) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS demande confirmation à l'utilisateur avant de changer l'app par défaut.
    static func makeFeuillet(then completion: @escaping @MainActor () -> Void) {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { _ in
            Task { @MainActor in completion() }
        }
    }
}
