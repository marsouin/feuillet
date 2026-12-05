import SwiftUI
import Observation
import LocalAuthentication
import Security
import FeuilletCore

/// Clés des réglages (UserDefaults / @AppStorage).
enum Prefs {
    static let libraryPath = "libraryPath"
    static let fontName = "editorFontName"
    static let fontSize = "editorFontSize"
    static let lineHeight = "editorLineHeight"
    static let lineWidth = "editorLineWidth"
    static let typewriter = "typewriterMode"
    static let focusParagraph = "focusParagraph"
    static let hideMarkup = "hideMarkup"
    static let versionMinutes = "versionIntervalMinutes"
    static let syncFileNames = "syncFileNames"
    static let author = "exportAuthor"
    static let accent = "feuilletAccent"
    static let appIcon = "appIcon"
    static let appearance = "appAppearance"
    static let backupEnabled = "backupEnabled"
    static let backupFolder = "backupFolder"
    static let backupEncrypted = "backupEncrypted"
    static let lockEnabled = "lockEnabled"
    static let lockDelay = "lockDelayMinutes"
    /// Zoom du texte de l'éditeur, en pour cent (⌘+ / ⌘- / ⌘0) : s'applique par-dessus la taille de police.
    static let zoom = "editorZoom"
    /// Transparence du fond de la fenêtre, de 0 (opaque) à 1.
    static let transparency = "windowTransparency"
    /// Intensité des traits, du survol et des champs, de 0 à 1 (comme le « Contrast » de Writer).
    static let contrast = "interfaceContrast"
    static let showSidebar = "showSidebar"
    static let sidebarWidth = "sidebarWidth"

    static func registerDefaults() {
        // Les anciens accents par défaut (vermillon foncé, puis orange) cèdent la place au rouge de l'icône.
        if ["#C8371F", "#F2502E"].contains(UserDefaults.standard.string(forKey: accent)?.uppercased() ?? "") {
            UserDefaults.standard.removeObject(forKey: accent)
        }
        UserDefaults.standard.register(defaults: [
            fontName: "system-serif",
            fontSize: 17.0,
            lineHeight: 1.5,
            lineWidth: 680.0,
            typewriter: false,
            focusParagraph: false,
            hideMarkup: true,
            versionMinutes: 5.0,
            syncFileNames: true,
            author: NSFullUserName(),
            accent: Accent.standard,
            zoom: 100.0,
            transparency: 0.0,
            contrast: 0.16,
            showSidebar: true,
            sidebarWidth: 250.0,
            appIcon: AppIcon.standard.rawValue,
            appearance: AppAppearance.system.rawValue,
            backupEnabled: true,
            backupFolder: "",
            backupEncrypted: false,
            lockEnabled: false,
            lockDelay: 5.0,
        ])
    }
}

/// La phrase secrète des sauvegardes chiffrées, gardée dans le trousseau de macOS.
enum BackupSecret {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "fyi.alexis.feuillet.sauvegardes",
            kSecAttrAccount as String: "phrase-secrete",
        ]
    }

    static func load() -> String? {
        var query = self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Enregistre la phrase. Renvoie nil si tout va bien, sinon le message d'erreur du trousseau.
    static func save(_ passphrase: String) -> String? {
        let data = Data(passphrase.utf8)
        // On met à jour l'entrée si elle existe (même créée par une autre version de l'app), sinon on la crée.
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = String(localized: "Feuillet (sauvegardes chiffrées)")
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            // Dernier recours : l'entrée existe mais ne se laisse pas modifier. On la remplace.
            SecItemDelete(query as CFDictionary)
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = String(localized: "Feuillet (sauvegardes chiffrées)")
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status != errSecSuccess else { return nil }
        let detail = (SecCopyErrorMessageString(status, nil) as String?) ?? String(localized: "erreur inconnue")
        return "\(detail) (code \(status))"
    }
}

/// Demande de nom pour un groupe (création ou renommage).
enum GroupPrompt: Identifiable {
    case create(parent: SheetGroup?)
    case rename(SheetGroup)

    var id: String {
        switch self {
        case .create(let parent): return "create-\(parent?.id.uuidString ?? "root")"
        case .rename(let group): return "rename-\(group.id.uuidString)"
        }
    }
}

struct ExportRequest: Identifiable {
    let id = UUID()
    let title: String
    let sheets: [Sheet]
}

/// Un des deux états d'une feuille que l'on compare : le texte en cours d'édition, ou une version.
enum VersionSide: Hashable {
    case current
    /// Identifiant de la version (`SheetVersion.id`).
    case version(String)
}

/// Demande d'ouverture de la comparaison de versions.
struct VersionComparison: Identifiable {
    let id = UUID()
    let before: VersionSide
    let after: VersionSide
}

@MainActor
@Observable
final class AppModel {
    // MARK: État observé

    var root = SheetGroup(id: LibraryStore.rootID, url: URL(fileURLWithPath: NSTemporaryDirectory()), name: String(localized: "Bibliothèque"))
    var selectedGroupID: UUID? = LibraryStore.rootID
    var selectedSheetIDs: Set<UUID> = []

    /// Feuille ouverte dans l'éditeur (exactement une feuille sélectionnée).
    var editingSheetID: UUID?
    /// Texte de la feuille ouverte, à jour à chaque frappe. Volontairement non observé : le redessiner à
    /// chaque touche ne sert à rien, l'éditeur l'a déjà. Les vues suivent `liveStats` et `outline`, mis à
    /// jour après une courte pause, et l'éditeur suit `textRevision`.
    @ObservationIgnored var text = ""
    /// Change quand le texte est remplacé hors de l'éditeur (ouverture, restauration, modification extérieure).
    var textRevision = 0
    var liveStats = TextStats.zero
    /// Les titres de la feuille ouverte, pour le plan en marge.
    var outline: [Heading] = []
    /// La feuille ouverte a été modifiée par une autre app alors qu'on avait des changements non enregistrés.
    var hasExternalConflict = false
    var versions: [SheetVersion] = []

    var todayWords = 0
    var recentDays: [DayCount] = []
    var streak = 0

    var backups: [LibraryBackup] = []
    var isBackingUp = false
    var backupMessage: String?
    /// Sauvegarde chiffrée à restaurer dont il faut saisir la phrase secrète.
    var passphraseRequest: LibraryBackup?
    /// Fenêtre masquée tant que l'utilisateur ne s'est pas authentifié (Touch ID ou mot de passe du Mac).
    var isLocked = false

    var errorMessage: String?
    var exportRequest: ExportRequest?
    /// Comparaison de versions à afficher.
    var comparison: VersionComparison?
    var groupPrompt: GroupPrompt?
    var isVersionPromptPresented = false
    /// Mode concentration : plus rien que le texte.
    var isFocusMode = false
    /// Palette ⌘P ouverte.
    var isPalettePresented = false
    /// Feuille dont les infos (⇧⌘I) sont affichées.
    var infoSheetID: UUID?
    /// L'éditeur prend-il le clavier à l'ouverture d'une feuille ? Non quand on l'ouvre depuis la barre latérale.
    var editorTakesFocus = true
    /// La barre latérale a-t-elle le clavier ? (⌘⌫ y met la sélection à la corbeille.)
    var isSidebarFocused = false
    /// Groupe à déplier dans la barre latérale (avec ses parents), demandé par la palette ou une ouverture.
    var groupToReveal: UUID?
    /// Fenêtre floutée, le temps que quelqu'un passe derrière l'écran.
    var isBlurred = false
    var libraryURL: URL

    // MARK: Coulisses

    @ObservationIgnored private var store: LibraryStore
    @ObservationIgnored private var versionStore: VersionStore
    @ObservationIgnored private var journal: WritingLog
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    /// Date de modification de la feuille ouverte après notre dernière lecture ou écriture.
    @ObservationIgnored private var knownModification: Date?
    @ObservationIgnored private var watcher: LibraryWatcher?
    /// Position du curseur dans l'éditeur (pour « Scinder ici »).
    @ObservationIgnored var caretLocation = 0
    @ObservationIgnored private var isAuthenticating = false
    /// Ce qui avait le clavier avant le flou, pour le lui rendre ensuite.
    @ObservationIgnored private weak var responderBeforeBlur: NSResponder?
    @ObservationIgnored private var resignedAt: Date?
    @ObservationIgnored private var lastBackupCheck: Date?

    init() {
        Prefs.registerDefaults()
        let store = Self.openStore(at: Self.preferredLibraryURL())
        self.store = store
        self.versionStore = VersionStore(supportDirectory: store.supportDirectory)
        self.journal = WritingLog(supportDirectory: store.supportDirectory)
        self.libraryURL = store.root
        reload()
        seedIfEmpty()
        refreshJournal()
        isLocked = UserDefaults.standard.bool(forKey: Prefs.lockEnabled)
        startWatching()
    }

    static func preferredLibraryURL() -> URL {
        if let path = UserDefaults.standard.string(forKey: Prefs.libraryPath), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return documents.appendingPathComponent("Feuillet", isDirectory: true)
    }

    /// Cache des résumés de feuilles, hors de la bibliothèque pour ne pas le synchroniser.
    private static var cacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "fyi.alexis.feuillet", isDirectory: true)
    }

    private static func openStore(at url: URL) -> LibraryStore {
        if let store = try? LibraryStore(root: url, cacheDirectory: cacheDirectory) { return store }
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Feuillet", isDirectory: true)
        if let store = try? LibraryStore(root: home, cacheDirectory: cacheDirectory) { return store }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Feuillet", isDirectory: true)
        // Dernier recours : le dossier temporaire est toujours accessible en écriture.
        return try! LibraryStore(root: temporary)
    }

    // MARK: Accès

    var currentGroup: SheetGroup {
        selectedGroupID.flatMap { root.findGroup($0) } ?? root
    }

    var editingSheet: Sheet? {
        editingSheetID.flatMap { root.findSheet($0) }
    }

    /// Feuilles sélectionnées, dans l'ordre de la liste.
    var selectedSheets: [Sheet] {
        currentGroup.sheets.filter { selectedSheetIDs.contains($0.id) }
    }

    func sheets(for ids: Set<UUID>) -> [Sheet] {
        currentGroup.sheets.filter { ids.contains($0.id) }
    }

    // MARK: Chargement

    func reload() {
        do {
            root = try store.loadTree()
        } catch {
            report(error)
        }
        if let groupID = selectedGroupID, root.findGroup(groupID) == nil {
            selectedGroupID = LibraryStore.rootID
        }
        let valid = Set(currentGroup.sheets.map(\.id))
        let kept = selectedSheetIDs.intersection(valid)
        if kept != selectedSheetIDs { selectedSheetIDs = kept }
    }

    private func seedIfEmpty() {
        guard root.sheets.isEmpty, root.groups.isEmpty else { return }
        let welcome = AppLanguage.isFrench ? Self.welcomeFrench : Self.welcomeEnglish
        if let id = try? store.createSheet(in: root.url, text: welcome) {
            journal.setBaseline(TextStats(text: welcome).words, for: id)
            reload()
            selectedSheetIDs = [id]
            selectionDidChange()
        }
    }

    /// La feuille de bienvenue, dans la langue de l'interface.
    private static let welcomeFrench = """
        # Bienvenue dans Feuillet

        Une feuille, c'est un fichier Markdown dans ta bibliothèque. La première ligne lui sert de titre.

        - **⌘N** crée une feuille, **⇧⌘N** un groupe.
        - Glisse les feuilles pour les réordonner ; « Coller à la suivante » les enchaîne à l'export.
        - **⌘S** enregistre une version nommée. Le reste est sauvegardé tout seul, avec un historique automatique.
        - **⇧⌘E** exporte en PDF, ePub, HTML, Word ou Markdown.

        Pour ::surligner un passage:: : ⇧⌘H. Pour glisser une note au fil du texte ++comme celle-ci++ : ⇧⌘M.

        %% Une ligne qui commence par deux pour-cent est une note pour toi. Comme les notes entre ++, elle ne part jamais à l'export.

        > Écris d'abord, mets en forme ensuite.

        """

    private static let welcomeEnglish = """
        # Welcome to Feuillet

        A sheet is a Markdown file in your library. Its first line is its title.

        - **⌘N** creates a sheet, **⇧⌘N** a group.
        - Drag sheets to reorder them; "Glue to next" joins them at export.
        - **⌘S** saves a named version. Everything else is saved on its own, with an automatic history.
        - **⇧⌘E** exports to PDF, ePub, HTML, Word or Markdown.

        To ::highlight a passage::, press ⇧⌘H. To slip a note into the text ++like this one++, press ⇧⌘M.

        %% A line that starts with two percent signs is a note to yourself. Like notes between ++, it never goes out at export.

        > Write first, format later.

        """

    func changeLibrary(to url: URL) {
        closeEditingSheet()
        do {
            let newStore = try LibraryStore(root: url, cacheDirectory: Self.cacheDirectory)
            store = newStore
            versionStore = VersionStore(supportDirectory: newStore.supportDirectory)
            journal = WritingLog(supportDirectory: newStore.supportDirectory)
            libraryURL = newStore.root
            UserDefaults.standard.set(newStore.root.path, forKey: Prefs.libraryPath)
            selectedGroupID = LibraryStore.rootID
            selectedSheetIDs = []
            reload()
            seedIfEmpty()
            refreshJournal()
            startWatching()
        } catch {
            report(error)
        }
    }

    // MARK: Sélection et édition

    /// À appeler quand la sélection de feuilles change.
    func selectionDidChange() {
        let newID = selectedSheetIDs.count == 1 ? selectedSheetIDs.first : nil
        guard newID != editingSheetID else { return }
        closeEditingSheet()
        openSheet(newID)
    }

    private func openSheet(_ id: UUID?) {
        guard let id, let sheet = root.findSheet(id) else { return }
        do {
            replaceText(try store.readText(at: sheet.url))
        } catch {
            report(error)
            return
        }
        knownModification = Self.modificationDate(of: sheet.url)
        editingSheetID = id
        caretLocation = 0
        if !journal.hasBaseline(for: id) {
            journal.setBaseline(liveStats.words, for: id)
        }
        // On fige l'état trouvé à l'ouverture : c'est le point de retour le plus utile.
        if !text.isEmpty {
            _ = try? versionStore.autoSnapshotIfNeeded(sheetID: id, text: text, minInterval: versionInterval)
        }
        versionStore.prune(sheetID: id)
        versions = versionStore.versions(for: id)
    }

    private func closeEditingSheet() {
        flush()
        if let id = editingSheetID, let sheet = root.findSheet(id), UserDefaults.standard.bool(forKey: Prefs.syncFileNames) {
            if let newURL = try? store.syncFileName(of: sheet.url, title: sheet.title), newURL != sheet.url {
                root.updateSheet(id) { $0.url = newURL }
            }
        }
        editingSheetID = nil
        replaceText("")
        knownModification = nil
        hasExternalConflict = false
        versions = []
    }

    /// Remplace le texte hors de l'éditeur : stats et plan tout de suite, et l'éditeur se recharge.
    private func replaceText(_ newText: String) {
        statsTask?.cancel()
        text = newText
        liveStats = TextStats(text: newText)
        outline = MarkdownHighlighter.headings(in: newText)
        textRevision += 1
    }

    /// Lue sur le disque à chaque fois : une URL garde ses valeurs en cache jusqu'au prochain tour de la boucle
    /// d'événements, et la date lue juste après notre propre écriture serait l'ancienne (faux conflit ensuite).
    static func modificationDate(of url: URL) -> Date? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try? fresh.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private var versionInterval: TimeInterval {
        max(1, UserDefaults.standard.double(forKey: Prefs.versionMinutes)) * 60
    }

    /// Appelé par l'éditeur à chaque frappe. Les stats et le plan attendent une pause de 150 ms :
    /// les recalculer sur tout le texte à chaque touche ralentirait la frappe dans un long chapitre.
    func textDidChange(_ newText: String) {
        guard editingSheetID != nil else { return }
        text = newText
        dirty = true
        statsTask?.cancel()
        statsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            self.liveStats = TextStats(text: self.text)
            self.outline = MarkdownHighlighter.headings(in: self.text)
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Écrit la feuille en cours sur le disque si elle a changé, sauf si une autre app l'a modifiée entre-temps.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard dirty, !hasExternalConflict, let id = editingSheetID, let sheet = root.findSheet(id) else { return }
        if let known = knownModification, let current = Self.modificationDate(of: sheet.url), current > known {
            hasExternalConflict = true
            return
        }
        dirty = false
        do {
            try store.writeText(text, to: sheet.url)
            knownModification = Self.modificationDate(of: sheet.url)
            let stats = TextStats(text: text)
            let title = SheetText.title(of: text)
            let preview = SheetText.preview(of: text)
            root.updateSheet(id) {
                $0.title = title
                $0.preview = preview
                $0.stats = stats
                $0.modified = Date()
            }
            journal.record(sheetID: id, words: stats.words)
            refreshJournal()
            if try versionStore.autoSnapshotIfNeeded(sheetID: id, text: text, minInterval: versionInterval) != nil {
                versions = versionStore.versions(for: id)
            }
        } catch {
            report(error)
        }
    }

    private func refreshJournal() {
        todayWords = journal.words()
        recentDays = journal.lastDays(14)
        streak = journal.streak()
    }

    /// Ferme l'éditeur, exécute une opération sur la bibliothèque, recharge, puis rouvre ce qui est sélectionné.
    private func performLibraryChange(_ body: () throws -> Void) {
        closeEditingSheet()
        do {
            try body()
        } catch {
            report(error)
        }
        reload()
        selectionDidChange()
    }

    // MARK: Feuilles

    func newSheet() {
        editorTakesFocus = true
        var created: UUID?
        let group = currentGroup
        let after = selectedSheets.last?.id
        performLibraryChange {
            let id = try store.createSheet(in: group.url, text: "", after: after)
            journal.setBaseline(0, for: id)
            created = id
        }
        if let created {
            selectedSheetIDs = [created]
            selectionDidChange()
        }
    }

    func deleteSheets(_ ids: Set<UUID>) {
        let targets = sheets(for: ids)
        guard !targets.isEmpty else { return }
        // La voisine à rouvrir ensuite : la suivante, sinon la précédente.
        let order = currentGroup.sheets.map(\.id)
        let lastIndex = order.lastIndex { ids.contains($0) } ?? 0
        let neighbor = order[(lastIndex + 1)...].first { !ids.contains($0) }
            ?? order[..<lastIndex].last { !ids.contains($0) }
        performLibraryChange {
            for sheet in targets {
                // L'URL a pu changer à la fermeture de l'éditeur (fichier renommé d'après le titre).
                let url = root.findSheet(sheet.id)?.url ?? sheet.url
                try store.trash(url)
                journal.forget(sheet.id)
            }
        }
        if let neighbor, root.findSheet(neighbor) != nil, selectedSheetIDs.isEmpty {
            selectedSheetIDs = [neighbor]
            selectionDidChange()
        }
    }

    func duplicateSheets(_ ids: Set<UUID>) {
        let targets = sheets(for: ids)
        performLibraryChange {
            for sheet in targets {
                let url = root.findSheet(sheet.id)?.url ?? sheet.url
                let copy = try store.duplicateSheet(at: url, id: sheet.id)
                journal.setBaseline(sheet.stats.words, for: copy)
            }
        }
    }

    func moveSheets(_ ids: Set<UUID>, to group: SheetGroup) {
        let targets = sheets(for: ids)
        performLibraryChange {
            for sheet in targets {
                let url = root.findSheet(sheet.id)?.url ?? sheet.url
                try store.moveSheet(at: url, to: group.url)
            }
        }
    }

    func reorderSheets(fromOffsets source: IndexSet, toOffset destination: Int) {
        let group = currentGroup
        var ids = group.sheets.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        do {
            try store.setSheetOrder(in: group.url, ids: ids)
        } catch {
            report(error)
        }
        reload()
    }

    /// Colle (ou décolle) chaque feuille à celle qui la suit.
    func toggleGlue(_ ids: Set<UUID>) {
        let targets = sheets(for: ids)
        guard !targets.isEmpty else { return }
        let glue = !targets.allSatisfy(\.glued)
        do {
            for sheet in targets { try store.setGlued(glue, sheetAt: sheet.url) }
        } catch {
            report(error)
        }
        reload()
    }

    /// Fusionne les feuilles sélectionnées dans la première.
    func mergeSheets(_ ids: Set<UUID>) {
        let targets = sheets(for: ids)
        guard targets.count > 1, let first = targets.first else { return }
        performLibraryChange {
            let current = targets.map { root.findSheet($0.id) ?? $0 }
            // Filet de sécurité : la première feuille garde une version d'avant fusion.
            let firstText = try store.readText(at: current[0].url)
            _ = try? versionStore.snapshot(sheetID: first.id, text: firstText, label: String(localized: "Avant fusion"), manual: false)
            try store.mergeSheets(current.map(\.url))
            let total = current.reduce(0) { $0 + $1.stats.words }
            journal.setBaseline(total, for: first.id)
            for sheet in current.dropFirst() { journal.forget(sheet.id) }
        }
        selectedSheetIDs = [first.id]
        selectionDidChange()
    }

    /// Coupe la feuille en cours en deux à la position du curseur.
    func splitAtCaret() {
        guard let id = editingSheetID, let sheet = root.findSheet(id) else { return }
        flush()
        let ns = text as NSString
        let location = min(max(0, caretLocation), ns.length)
        let head = ns.substring(to: location).trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = ns.substring(from: location).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty, !tail.isEmpty else { return }
        let original = text
        var created: UUID?
        performLibraryChange {
            _ = try? versionStore.snapshot(sheetID: id, text: original, label: String(localized: "Avant scission"), manual: false)
            let url = root.findSheet(id)?.url ?? sheet.url
            try store.writeText(head + "\n", to: url)
            journal.setBaseline(TextStats(text: head).words, for: id)
            let newID = try store.createSheet(in: url.deletingLastPathComponent(), text: tail + "\n", after: id)
            journal.setBaseline(TextStats(text: tail).words, for: newID)
            created = newID
        }
        if let created {
            selectedSheetIDs = [created]
            selectionDidChange()
        }
    }

    func setGoal(_ goal: Goal?, forSheet id: UUID) {
        guard let sheet = root.findSheet(id) else { return }
        do {
            try store.setGoal(goal, sheetAt: sheet.url)
            root.updateSheet(id) { $0.goal = goal }
        } catch {
            report(error)
        }
    }

    // MARK: Groupes

    func newGroup(named name: String, in parent: SheetGroup? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let parentURL = (parent ?? root).url
        var created: UUID?
        do {
            created = try store.createGroup(in: parentURL, name: trimmed)
        } catch {
            report(error)
        }
        reload()
        if let created { selectedGroupID = created }
    }

    func renameGroup(_ group: SheetGroup, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, group.id != LibraryStore.rootID else { return }
        performLibraryChange {
            let url = root.findGroup(group.id)?.url ?? group.url
            try store.renameGroup(at: url, to: trimmed)
        }
    }

    func deleteGroup(_ group: SheetGroup) {
        guard group.id != LibraryStore.rootID else { return }
        performLibraryChange {
            let current = root.findGroup(group.id) ?? group
            for sheet in current.allSheets { journal.forget(sheet.id) }
            try store.trash(current.url)
        }
    }

    func setGoal(_ goal: Goal?, forGroup group: SheetGroup) {
        do {
            try store.setGoal(goal, groupAt: group.url)
        } catch {
            report(error)
        }
        reload()
    }

    // MARK: Modifications extérieures

    /// Surveille la bibliothèque : un fichier modifié par une autre app (ou par iCloud depuis un autre Mac)
    /// apparaît aussitôt, et la feuille ouverte se recharge si on n'y a rien changé.
    private func startWatching() {
        watcher = LibraryWatcher(root: libraryURL) { [weak self] paths in
            self?.libraryDidChangeOnDisk(paths)
        }
    }

    private func libraryDidChangeOnDisk(_ paths: Set<String>) {
        // Nos propres enregistrements de la feuille ouverte réveillent aussi le guetteur : rien à faire.
        if let sheet = editingSheet, paths == [sheet.url.standardizedFileURL.path],
           Self.modificationDate(of: sheet.url) == knownModification {
            return
        }
        reload()
        guard let id = editingSheetID, let sheet = root.findSheet(id),
              let current = Self.modificationDate(of: sheet.url),
              let known = knownModification, current > known else { return }
        if dirty {
            hasExternalConflict = true
        } else {
            reloadEditingSheetFromDisk()
        }
    }

    /// Reprend la feuille ouverte telle qu'elle est sur le disque.
    func reloadEditingSheetFromDisk() {
        hasExternalConflict = false
        guard let id = editingSheetID, let sheet = root.findSheet(id) else { return }
        saveTask?.cancel()
        dirty = false
        do {
            replaceText(try store.readText(at: sheet.url))
            knownModification = Self.modificationDate(of: sheet.url)
        } catch {
            report(error)
        }
    }

    /// Conflit : on garde le texte de l'éditeur et on écrase la version du disque (une version de celle-ci
    /// est d'abord enregistrée dans l'historique, pour pouvoir y revenir).
    func keepEditorVersion() {
        if let id = editingSheetID, let sheet = root.findSheet(id), let theirs = try? store.readText(at: sheet.url) {
            _ = try? versionStore.snapshot(sheetID: id, text: theirs, label: String(localized: "Modifiée par une autre app"), manual: true)
            versions = versionStore.versions(for: id)
        }
        hasExternalConflict = false
        knownModification = nil
        dirty = true
        flush()
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Fichiers ouverts depuis le Finder

    /// Le fichier fait-il partie de la bibliothèque ? (Hors des dossiers cachés, où vivent les versions.)
    func isInLibrary(_ url: URL) -> Bool {
        let rootPath = libraryURL.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return false }
        let relative = path.dropFirst(rootPath.count + 1).split(separator: "/")
        return !relative.contains { $0.hasPrefix(".") }
    }

    /// Sélectionne la feuille de la bibliothèque qui correspond à ce fichier. Faux si elle n'existe pas.
    @discardableResult
    func reveal(_ url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        func find() -> (group: SheetGroup, sheet: Sheet)? {
            for (group, _) in root.flattened() {
                if let sheet = group.sheets.first(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL.path == target }) {
                    return (group, sheet)
                }
            }
            return nil
        }
        // Un fichier tout juste déposé dans le dossier n'est pas encore dans l'arbre.
        if find() == nil {
            flush()
            reload()
        }
        guard let (_, sheet) = find() else { return false }
        open(sheetID: sheet.id)
        return true
    }

    /// Ouvre une feuille où qu'elle soit : son groupe, puis la feuille. `location` : position où amener le curseur.
    func open(sheetID id: UUID, at location: Int? = nil, focusEditor: Bool = true) {
        guard let group = root.parent(ofSheet: id) else { return }
        editorTakesFocus = focusEditor
        selectedGroupID = group.id
        selectedSheetIDs = [id]
        groupToReveal = group.id
        selectionDidChange()
        if let location {
            // L'éditeur charge la feuille au prochain passage : on attend qu'il soit prêt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NotificationCenter.default.post(name: .feuilletScrollTo, object: location)
            }
        }
    }

    /// Infos d'une feuille, dans une bulle sur sa ligne de la barre latérale (qu'on rend visible si besoin).
    func showInfo(for id: UUID? = nil) {
        guard let id = id ?? (selectedSheetIDs.count == 1 ? selectedSheetIDs.first : editingSheetID) else {
            NSSound.beep()
            return
        }
        isFocusMode = false
        UserDefaults.standard.set(true, forKey: Prefs.showSidebar)
        groupToReveal = root.parent(ofSheet: id)?.id
        infoSheetID = id
    }

    // MARK: Barre latérale

    /// Sélection depuis l'arbre de la barre latérale. Une sélection multiple reste dans un seul groupe
    /// (celui de `anchor`) : fusion, collage et export travaillent sur des feuilles voisines.
    func selectSheets(_ ids: Set<UUID>, anchor: UUID) {
        guard let group = root.parent(ofSheet: anchor) else { return }
        editorTakesFocus = false
        let inGroup = ids.intersection(group.sheets.map(\.id))
        selectedGroupID = group.id
        selectedSheetIDs = inGroup.isEmpty ? [anchor] : inGroup
    }

    /// Feuille précédente (-1) ou suivante (1), dans l'ordre de la barre latérale : à chaque niveau,
    /// les sous-groupes puis les feuilles.
    func openAdjacentSheet(_ delta: Int, focusEditor: Bool = true) {
        func walk(_ group: SheetGroup) -> [UUID] {
            group.groups.flatMap(walk) + group.sheets.map(\.id)
        }
        let order = walk(root)
        guard !order.isEmpty else { return }
        let current = editingSheetID.flatMap { order.firstIndex(of: $0) }
        let next = current.map { $0 + delta } ?? (delta > 0 ? 0 : order.count - 1)
        guard order.indices.contains(next) else { return NSSound.beep() }
        open(sheetID: order[next], focusEditor: focusEditor)
    }

    /// ⌘⌫ : dans la barre latérale, la sélection part à la corbeille ; ailleurs, le raccourci garde son sens
    /// habituel (dans le texte, effacer jusqu'au début de la ligne).
    func deleteCommand() {
        let isTyping = NSApp.keyWindow?.firstResponder is NSTextView
        if isSidebarFocused, !isTyping, !selectedSheetIDs.isEmpty {
            deleteSheets(selectedSheetIDs)
        } else {
            NSApp.sendAction(#selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
        }
    }

    /// Montre un groupe dans la barre latérale (palette ⌘P).
    func revealGroup(_ id: UUID) {
        UserDefaults.standard.set(true, forKey: Prefs.showSidebar)
        isFocusMode = false
        groupToReveal = id
    }

    /// Nouvelle feuille dans un groupe donné (menu contextuel de la barre latérale).
    func newSheet(in group: SheetGroup) {
        selectedGroupID = group.id
        selectedSheetIDs = []
        newSheet()
    }

    /// Glisser-déposer sur une feuille : les feuilles déplacées viennent juste avant elle, dans son groupe.
    func dropSheets(_ ids: [UUID], before target: UUID) {
        guard !ids.isEmpty, !ids.contains(target), let group = root.parent(ofSheet: target) else { return }
        flush()
        let outsiders = ids.filter { root.parent(ofSheet: $0)?.id != group.id }
        if !outsiders.isEmpty {
            moveSheetsAnywhere(outsiders, to: group)
        }
        guard let current = root.findGroup(group.id) else { return }
        var order = current.sheets.map(\.id).filter { !ids.contains($0) }
        let index = order.firstIndex(of: target) ?? order.endIndex
        order.insert(contentsOf: ids.filter { id in current.sheets.contains { $0.id == id } }, at: index)
        do {
            try store.setSheetOrder(in: current.url, ids: order)
        } catch {
            report(error)
        }
        reload()
    }

    /// Glisser-déposer sur un groupe : les feuilles y partent, à la fin.
    func dropSheets(_ ids: [UUID], into group: SheetGroup) {
        let outsiders = ids.filter { root.parent(ofSheet: $0)?.id != group.id }
        guard !outsiders.isEmpty else { return }
        moveSheetsAnywhere(outsiders, to: group)
        groupToReveal = group.id
    }

    /// Déplace des feuilles de n'importe quel groupe. La feuille ouverte reste ouverte (son fichier a changé
    /// de dossier, mais pas d'identifiant).
    private func moveSheetsAnywhere(_ ids: [UUID], to group: SheetGroup) {
        let reopen = editingSheetID
        let selection = selectedSheetIDs
        performLibraryChange {
            for id in ids {
                guard let sheet = root.findSheet(id) else { continue }
                try store.moveSheet(at: sheet.url, to: group.url)
            }
        }
        if let reopen, let parent = root.parent(ofSheet: reopen) {
            selectedGroupID = parent.id
            selectedSheetIDs = selection.intersection(parent.sheets.map(\.id))
            if selectedSheetIDs.isEmpty { selectedSheetIDs = [reopen] }
            selectionDidChange()
        }
    }

    /// Le groupe sélectionné a changé : la sélection de feuilles ne survit que si elle est dans ce groupe
    /// (c'est le cas quand on ouvre une feuille d'un autre groupe par la palette ou le Finder).
    func groupSelectionDidChange() {
        let valid = Set(currentGroup.sheets.map(\.id))
        if !selectedSheetIDs.isSubset(of: valid) { selectedSheetIDs = [] }
    }

    /// Toutes les feuilles de la bibliothèque, avec le chemin de leur groupe (« Roman › Partie 1 »).
    var allSheets: [(sheet: Sheet, path: String)] {
        func walk(_ group: SheetGroup, path: String) -> [(sheet: Sheet, path: String)] {
            group.sheets.map { ($0, path) } + group.groups.flatMap { child in
                walk(child, path: path.isEmpty ? child.name : path + " › " + child.name)
            }
        }
        return walk(root, path: "")
    }

    /// Tous les groupes, avec leur chemin.
    var allGroups: [(group: SheetGroup, path: String)] {
        func walk(_ group: SheetGroup, path: String) -> [(group: SheetGroup, path: String)] {
            group.groups.flatMap { child -> [(group: SheetGroup, path: String)] in
                let childPath = path.isEmpty ? child.name : path + " › " + child.name
                return [(child, childPath)] + walk(child, path: childPath)
            }
        }
        return walk(root, path: "")
    }

    // MARK: Versions

    func saveVersion(label: String) {
        guard let id = editingSheetID else { return }
        flush()
        do {
            try versionStore.snapshot(sheetID: id, text: text, label: label.trimmingCharacters(in: .whitespaces), manual: true)
            versions = versionStore.versions(for: id)
        } catch {
            report(error)
        }
    }

    func text(of version: SheetVersion) -> String {
        (try? versionStore.text(of: version)) ?? ""
    }

    /// La version enregistrée juste avant celle-ci, s'il y en a une.
    func version(before version: SheetVersion) -> SheetVersion? {
        guard let index = versions.firstIndex(of: version), index + 1 < versions.count else { return nil }
        return versions[index + 1]
    }

    /// Compare une version avec une version plus récente, ou avec le texte actuel.
    func compare(_ version: SheetVersion, with newer: SheetVersion? = nil) {
        comparison = VersionComparison(
            before: .version(version.id),
            after: newer.map { VersionSide.version($0.id) } ?? .current
        )
    }

    /// Ouvre la comparaison sur la dernière version qui diffère du texte actuel.
    func compareLatest() {
        guard editingSheetID != nil, let latest = versions.first else {
            NSSound.beep()
            return
        }
        let current = text
        let differing = versions.prefix(20).first { self.text(of: $0) != current }
        compare(differing ?? latest)
    }

    func restore(_ version: SheetVersion) {
        guard let id = editingSheetID, let sheet = root.findSheet(id) else { return }
        flush()
        do {
            let restored = try versionStore.text(of: version)
            try versionStore.snapshot(sheetID: id, text: text, label: String(localized: "Avant restauration"), manual: false)
            try store.writeText(restored, to: sheet.url)
            knownModification = Self.modificationDate(of: sheet.url)
            replaceText(restored)
            let stats = liveStats
            root.updateSheet(id) {
                $0.title = SheetText.title(of: restored)
                $0.preview = SheetText.preview(of: restored)
                $0.stats = stats
                $0.modified = Date()
            }
            // Restaurer n'est pas écrire : le journal repart du texte restauré.
            journal.setBaseline(stats.words, for: id)
            versions = versionStore.versions(for: id)
        } catch {
            report(error)
        }
    }

    func rename(_ version: SheetVersion, to label: String) {
        guard let id = editingSheetID else { return }
        do {
            try versionStore.setLabel(label.trimmingCharacters(in: .whitespaces), for: version, sheetID: id)
            versions = versionStore.versions(for: id)
        } catch {
            report(error)
        }
    }

    func delete(_ version: SheetVersion) {
        guard let id = editingSheetID else { return }
        do {
            try versionStore.delete(version, sheetID: id)
            versions = versionStore.versions(for: id)
        } catch {
            report(error)
        }
    }

    // MARK: Export

    /// Exporte la sélection ; sans sélection, tout le groupe courant (sous-groupes compris).
    func requestExport() {
        flush()
        let selection = selectedSheets
        if selection.count == 1, let only = selection.first {
            exportRequest = ExportRequest(title: only.title, sheets: [only])
        } else if selection.count > 1 {
            exportRequest = ExportRequest(title: currentGroup.name, sheets: selection)
        } else {
            let all = currentGroup.allSheets
            guard !all.isEmpty else { return }
            exportRequest = ExportRequest(title: currentGroup.name, sheets: all)
        }
    }

    func exportChapters(for request: ExportRequest) -> [ExportChapter] {
        let pairs: [(sheet: Sheet, text: String)] = request.sheets.map { sheet in
            let current = root.findSheet(sheet.id) ?? sheet
            return (current, (try? store.readText(at: current.url)) ?? "")
        }
        return Exporter.chapters(from: pairs)
    }

    // MARK: Sauvegardes

    static var iCloudDrive: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    static var isICloudDriveAvailable: Bool {
        FileManager.default.fileExists(atPath: iCloudDrive.path)
    }

    /// iCloud Drive quand il est activé sur ce Mac, sinon le dossier Documents.
    static var defaultBackupFolder: URL {
        let parent: URL
        if isICloudDriveAvailable {
            parent = iCloudDrive
        } else {
            parent = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
        }
        // Le dossier porte le nom de la langue de l'interface ; s'il existe déjà sous son nom français
        // (sauvegardes faites avant un changement de langue), on le garde.
        let french = parent.appendingPathComponent("Sauvegardes Feuillet", isDirectory: true)
        if FileManager.default.fileExists(atPath: french.path) { return french }
        return parent.appendingPathComponent(String(localized: "Sauvegardes Feuillet"), isDirectory: true)
    }

    var backupFolder: URL {
        if let path = UserDefaults.standard.string(forKey: Prefs.backupFolder), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return Self.defaultBackupFolder
    }

    var isBackupInICloud: Bool {
        backupFolder.path.hasPrefix(Self.iCloudDrive.path)
    }

    func refreshBackups() {
        let folder = backupFolder
        Task {
            let list = await Task.detached { BackupStore.list(in: folder) }.value
            backups = list
        }
    }

    func backupNow() {
        runBackup(minInterval: nil)
    }

    /// Une sauvegarde par jour au plus, et seulement si quelque chose a changé.
    func autoBackupIfNeeded() {
        guard UserDefaults.standard.bool(forKey: Prefs.backupEnabled) else { return }
        if let last = lastBackupCheck, Date().timeIntervalSince(last) < 3600 { return }
        lastBackupCheck = Date()
        runBackup(minInterval: 20 * 3600)
    }

    private func runBackup(minInterval: TimeInterval?) {
        guard !isBackingUp else { return }
        flush()
        let library = libraryURL
        let folder = backupFolder
        let passphrase: String?
        if UserDefaults.standard.bool(forKey: Prefs.backupEncrypted) {
            // Chiffrement demandé mais phrase introuvable : on ne retombe surtout pas sur une sauvegarde en clair.
            guard let secret = BackupSecret.load() else {
                backupMessage = String(localized: "Sauvegarde impossible : la phrase secrète est introuvable dans le trousseau. Redéfinis-la dans les réglages.")
                return
            }
            passphrase = secret
        } else {
            passphrase = nil
        }
        isBackingUp = true
        Task {
            // La compression et l'accès à iCloud Drive se font hors du fil principal.
            let outcome = await Task.detached(priority: .utility) { () -> Result<[LibraryBackup], Error> in
                Result {
                    if let minInterval {
                        try BackupStore.createIfNeeded(library: library, in: folder, minInterval: minInterval, passphrase: passphrase)
                    } else {
                        try BackupStore.create(library: library, in: folder, passphrase: passphrase)
                        BackupStore.prune(in: folder)
                    }
                    return BackupStore.list(in: folder)
                }
            }.value
            isBackingUp = false
            switch outcome {
            case .success(let list):
                backups = list
                backupMessage = nil
            case .failure(let error):
                backupMessage = String(localized: "La sauvegarde a échoué : \(error.localizedDescription)")
            }
        }
    }

    /// Décompresse la sauvegarde dans un nouveau dossier à côté de la bibliothèque, puis l'ouvre.
    /// La bibliothèque en cours n'est ni modifiée ni supprimée.
    func restore(_ backup: LibraryBackup, passphrase: String? = nil) {
        passphraseRequest = nil
        let secret: String? = backup.isEncrypted ? (passphrase ?? BackupSecret.load()) : nil
        if backup.isEncrypted && secret == nil {
            passphraseRequest = backup
            return
        }
        flush()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH'h'mm"
        let backupDate = formatter.string(from: backup.date)
        let name = String(localized: "\(libraryURL.lastPathComponent) (sauvegarde du \(backupDate))")
        let target = libraryURL.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        isBackingUp = true
        Task {
            let outcome = await Task.detached { () -> Result<Void, Error> in
                Result { try BackupStore.restore(backup, to: target, passphrase: secret) }
            }.value
            isBackingUp = false
            switch outcome {
            case .success:
                changeLibrary(to: target)
            case .failure(let error):
                if let libraryError = error as? LibraryError, case .wrongPassphrase = libraryError {
                    // La phrase du trousseau (ou celle saisie) ne correspond pas à cette sauvegarde : on la redemande.
                    passphraseRequest = backup
                } else {
                    report(error)
                }
            }
        }
    }

    /// Supprime du dossier les sauvegardes en clair (après activation du chiffrement).
    func deleteUnencryptedBackups() {
        let plain = backups.filter { !$0.isEncrypted }
        let folder = backupFolder
        Task {
            let list = await Task.detached { () -> [LibraryBackup] in
                BackupStore.delete(plain)
                return BackupStore.list(in: folder)
            }.value
            backups = list
        }
    }

    // MARK: Verrouillage

    private var lockEnabled: Bool {
        UserDefaults.standard.bool(forKey: Prefs.lockEnabled)
    }

    private var lockDelay: TimeInterval {
        UserDefaults.standard.double(forKey: Prefs.lockDelay) * 60
    }

    func lock() {
        guard lockEnabled, !isLocked else { return }
        flush()
        // Une comparaison ouverte montrerait le texte par-dessus l'écran de verrouillage.
        comparison = nil
        setBlurred(false)
        isLocked = true
    }

    // MARK: Flou

    func toggleBlur() {
        setBlurred(!isBlurred)
    }

    /// Floute les fenêtres qui montrent du texte. Tant que c'est flou, le clavier n'écrit plus dans la feuille.
    func setBlurred(_ blurred: Bool) {
        guard blurred != isBlurred, !isLocked else { return }
        if blurred {
            let window = NSApp.keyWindow
            responderBeforeBlur = window?.firstResponder
            window?.makeFirstResponder(nil)
            isBlurred = true
            PrivacyBlur.show { [weak self] in
                self?.setBlurred(false)
            }
        } else {
            isBlurred = false
            PrivacyBlur.hide()
            if let view = responderBeforeBlur as? NSView {
                view.window?.makeFirstResponder(view)
            }
            responderBeforeBlur = nil
        }
    }

    func appDidResignActive() {
        flush()
        // La fenêtre Touch ID fait elle-même passer l'app à l'arrière-plan : on l'ignore.
        guard !isAuthenticating else { return }
        resignedAt = Date()
        if lockEnabled, lockDelay <= 0 { lock() }
        autoBackupIfNeeded()
    }

    func appDidBecomeActive() {
        guard lockEnabled, !isAuthenticating else { return }
        if !isLocked, let resignedAt, Date().timeIntervalSince(resignedAt) >= lockDelay { lock() }
        resignedAt = nil
        if isLocked { unlock() }
    }

    func unlock() {
        guard isLocked, !isAuthenticating else { return }
        let context = LAContext()
        var error: NSError?
        // Aucun moyen de s'authentifier sur ce Mac : on n'enferme pas l'utilisateur dehors.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isLocked = false
            return
        }
        isAuthenticating = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "déverrouiller votre bibliothèque")) { success, _ in
            Task { @MainActor in
                self.isAuthenticating = false
                if success {
                    self.resignedAt = nil
                    self.isLocked = false
                }
            }
        }
    }

    // MARK: Erreurs

    func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}
