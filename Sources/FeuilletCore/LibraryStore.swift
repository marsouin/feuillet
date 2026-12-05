import Foundation

/// La bibliothèque sur disque : des dossiers (groupes) et des fichiers Markdown (feuilles).
///
///     Bibliothèque/
///       .feuillet/            ← versions, journal d'écriture
///       .feuillet.json        ← ordre, identifiants, objectifs du dossier
///       Une feuille.md
///       Roman/
///         .feuillet.json
///         Chapitre 1.md
///
/// Tout reste lisible sans l'app : supprimer les fichiers cachés ne fait perdre
/// que l'ordre, les objectifs et l'historique.
public final class LibraryStore {
    public static let rootID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let sheetExtensions: Set<String> = ["md", "markdown", "txt"]
    static let metaName = ".feuillet.json"

    public let root: URL
    private let fm = FileManager.default

    /// Résumés des feuilles (titre, aperçu, stats) : on ne relit un fichier que s'il a changé de taille ou de date.
    private var summaries: [String: SheetSummary] = [:]
    /// Fichier où les résumés survivent d'un lancement à l'autre (nil : en mémoire seulement).
    private let summaryCacheURL: URL?
    private var seenSummaryKeys: Set<String> = []
    private var summariesChanged = false

    /// - Parameter cacheDirectory: dossier de cache de l'app (hors bibliothèque, pour ne pas le synchroniser).
    public init(root: URL, cacheDirectory: URL? = nil) throws {
        self.root = root.standardizedFileURL
        summaryCacheURL = cacheDirectory?.appendingPathComponent("feuilles-\(Self.stableHash(self.root.path)).json")
        try fm.createDirectory(at: self.root, withIntermediateDirectories: true)
        try fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        if let url = summaryCacheURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: SheetSummary].self, from: data) {
            summaries = decoded
        }
    }

    /// Empreinte FNV-1a : stable d'un lancement à l'autre, contrairement à `hashValue`.
    static func stableHash(_ string: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    public var supportDirectory: URL { root.appendingPathComponent(".feuillet", isDirectory: true) }

    // MARK: Lecture de l'arbre

    public func loadTree() throws -> SheetGroup {
        seenSummaryKeys = []
        var rootGroup = try loadGroup(at: root, id: Self.rootID, name: String(localized: "Bibliothèque"))
        rootGroup.goal = readMeta(root).goal
        // Les feuilles disparues sortent du cache.
        let stale = Set(summaries.keys).subtracting(seenSummaryKeys)
        if !stale.isEmpty {
            for key in stale { summaries[key] = nil }
            summariesChanged = true
        }
        saveSummariesIfNeeded()
        return rootGroup
    }

    /// Titre, aperçu et stats d'une feuille : depuis le cache si le fichier n'a pas bougé, sinon en le lisant.
    private func summary(of url: URL) -> (summary: SheetSummary, modified: Date) {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate ?? Date()
        let size = values?.fileSize ?? -1
        let key = String(url.standardizedFileURL.path.dropFirst(root.path.count))
        seenSummaryKeys.insert(key)
        if let cached = summaries[key], cached.matches(size: size, modified: modified) {
            return (cached, modified)
        }
        let text = (try? readText(at: url)) ?? ""
        let fresh = SheetSummary(
            size: size,
            modified: modified.timeIntervalSinceReferenceDate,
            title: SheetText.title(of: text),
            preview: SheetText.preview(of: text),
            stats: TextStats(text: text)
        )
        summaries[key] = fresh
        summariesChanged = true
        return (fresh, modified)
    }

    private func saveSummariesIfNeeded() {
        guard summariesChanged, let url = summaryCacheURL else { return }
        summariesChanged = false
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(summaries) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadGroup(at url: URL, id: UUID, name: String) throws -> SheetGroup {
        var meta = readMeta(url)
        let original = meta

        var directories: Set<String> = []
        var files: Set<String> = []
        for entry in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            let entryName = entry.lastPathComponent.precomposedStringWithCanonicalMapping
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                directories.insert(entryName)
            } else if Self.sheetExtensions.contains(entry.pathExtension.lowercased()) {
                files.insert(entryName)
            }
        }

        // Réconciliation : on garde l'ordre connu, on ajoute ce qui est apparu sur disque.
        meta.items.removeAll { !directories.contains($0.name) && !files.contains($0.name) }
        let known = Set(meta.items.map(\.name))
        let newcomers = directories.union(files).subtracting(known)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for newName in newcomers {
            meta.items.append(ItemMeta(id: UUID(), name: newName))
        }
        if meta != original { try? writeMeta(meta, in: url) }

        var group = SheetGroup(id: id, url: url, name: name, goal: meta.goal)
        for item in meta.items {
            let itemURL = url.appendingPathComponent(item.name)
            if directories.contains(item.name) {
                var child = try loadGroup(at: itemURL, id: item.id, name: item.name)
                child.goal = readMeta(itemURL).goal
                group.groups.append(child)
            } else {
                let (summary, modified) = summary(of: itemURL)
                group.sheets.append(Sheet(
                    id: item.id,
                    url: itemURL,
                    title: summary.title,
                    preview: summary.preview,
                    stats: summary.stats,
                    modified: modified,
                    glued: item.glued,
                    goal: item.goal
                ))
            }
        }
        return group
    }

    // MARK: Texte

    public func readText(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }

    public func writeText(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    // MARK: Création

    /// Crée une feuille. `after` : identifiant de la feuille après laquelle l'insérer (sinon en tête).
    @discardableResult
    public func createSheet(in groupURL: URL, text: String = "", after: UUID? = nil) throws -> UUID {
        let stem = SheetText.fileStem(for: SheetText.title(of: text))
        let name = uniqueName(stem: stem, ext: "md", in: groupURL)
        try writeText(text, to: groupURL.appendingPathComponent(name))
        let id = UUID()
        try mutateMeta(in: groupURL) { meta in
            let item = ItemMeta(id: id, name: name)
            if let after, let index = meta.items.firstIndex(where: { $0.id == after }) {
                meta.items.insert(item, at: index + 1)
            } else {
                meta.items.insert(item, at: 0)
            }
        }
        return id
    }

    @discardableResult
    public func createGroup(in parentURL: URL, name: String) throws -> UUID {
        let stem = SheetText.fileStem(for: name)
        let finalName = uniqueName(stem: stem, ext: nil, in: parentURL)
        try fm.createDirectory(at: parentURL.appendingPathComponent(finalName, isDirectory: true), withIntermediateDirectories: false)
        let id = UUID()
        try mutateMeta(in: parentURL) { $0.items.append(ItemMeta(id: id, name: finalName)) }
        return id
    }

    // MARK: Renommage

    @discardableResult
    public func renameGroup(at url: URL, to newName: String) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let oldName = url.lastPathComponent.precomposedStringWithCanonicalMapping
        let stem = SheetText.fileStem(for: newName)
        guard stem != oldName else { return url }
        let finalName = uniqueName(stem: stem, ext: nil, in: parent)
        let destination = parent.appendingPathComponent(finalName, isDirectory: true)
        try fm.moveItem(at: url, to: destination)
        try mutateMeta(in: parent) { meta in
            if let i = meta.items.firstIndex(where: { $0.name == oldName }) { meta.items[i].name = finalName }
        }
        return destination
    }

    /// Aligne le nom du fichier sur le titre de la feuille. Renvoie la nouvelle URL (ou l'ancienne si rien ne change).
    @discardableResult
    public func syncFileName(of sheetURL: URL, title: String) throws -> URL {
        let parent = sheetURL.deletingLastPathComponent()
        let oldName = sheetURL.lastPathComponent.precomposedStringWithCanonicalMapping
        let ext = sheetURL.pathExtension.isEmpty ? "md" : sheetURL.pathExtension
        let oldStem = (oldName as NSString).deletingPathExtension
        let stem = SheetText.fileStem(for: title)

        // Déjà bon, ou variante numérotée (« Titre 2 ») du même titre.
        if oldStem == stem { return sheetURL }
        if oldStem.hasPrefix(stem + " "), Int(oldStem.dropFirst(stem.count + 1)) != nil { return sheetURL }

        let finalName = uniqueName(stem: stem, ext: ext, in: parent)
        let destination = parent.appendingPathComponent(finalName)
        try fm.moveItem(at: sheetURL, to: destination)
        try mutateMeta(in: parent) { meta in
            if let i = meta.items.firstIndex(where: { $0.name == oldName }) { meta.items[i].name = finalName }
        }
        return destination
    }

    // MARK: Ordre, déplacement

    /// Impose l'ordre des feuilles d'un groupe (les identifiants absents restent à la fin, dans leur ordre).
    public func setSheetOrder(in groupURL: URL, ids: [UUID]) throws {
        try mutateMeta(in: groupURL) { meta in
            let rank = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
            let ordered = meta.items.enumerated().sorted { a, b in
                let ra = rank[a.element.id] ?? (ids.count + a.offset)
                let rb = rank[b.element.id] ?? (ids.count + b.offset)
                return ra < rb
            }
            meta.items = ordered.map(\.element)
        }
    }

    /// Déplace une feuille dans un autre groupe (à la fin). L'identifiant, l'objectif et l'historique suivent.
    @discardableResult
    public func moveSheet(at sheetURL: URL, to groupURL: URL) throws -> URL {
        let parent = sheetURL.deletingLastPathComponent()
        guard parent.standardizedFileURL != groupURL.standardizedFileURL else { return sheetURL }
        let oldName = sheetURL.lastPathComponent.precomposedStringWithCanonicalMapping
        guard var item = readMeta(parent).items.first(where: { $0.name == oldName }) else {
            throw LibraryError.unknownItem(oldName)
        }
        let stem = (oldName as NSString).deletingPathExtension
        let finalName = uniqueName(stem: stem, ext: sheetURL.pathExtension, in: groupURL)
        let destination = groupURL.appendingPathComponent(finalName)
        try fm.moveItem(at: sheetURL, to: destination)
        item.name = finalName
        item.glued = false
        try mutateMeta(in: parent) { $0.items.removeAll { $0.id == item.id } }
        try mutateMeta(in: groupURL) { $0.items.append(item) }
        return destination
    }

    // MARK: Attributs

    public func setGlued(_ glued: Bool, sheetAt url: URL) throws {
        try mutateItem(at: url) { $0.glued = glued }
    }

    public func setGoal(_ goal: Goal?, sheetAt url: URL) throws {
        try mutateItem(at: url) { $0.goal = goal }
    }

    public func setGoal(_ goal: Goal?, groupAt url: URL) throws {
        try mutateMeta(in: url) { $0.goal = goal }
    }

    // MARK: Suppression, duplication, fusion

    /// Envoie à la corbeille du Finder (ou, hors macOS, dans `.feuillet/Corbeille`).
    public func trash(_ url: URL) throws {
        let parent = url.deletingLastPathComponent()
        let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        #if os(macOS)
        try fm.trashItem(at: url, resultingItemURL: nil)
        #else
        let bin = supportDirectory.appendingPathComponent("Corbeille", isDirectory: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        try fm.moveItem(at: url, to: bin.appendingPathComponent("\(stamp)-\(name)"))
        #endif
        try mutateMeta(in: parent) { $0.items.removeAll { $0.name == name } }
    }

    @discardableResult
    public func duplicateSheet(at url: URL, id: UUID) throws -> UUID {
        let text = try readText(at: url)
        return try createSheet(in: url.deletingLastPathComponent(), text: text, after: id)
    }

    /// Fusionne plusieurs feuilles (dans l'ordre donné) dans la première ; les autres partent à la corbeille.
    public func mergeSheets(_ urls: [URL]) throws {
        guard let first = urls.first, urls.count > 1 else { return }
        let texts = try urls.map { try readText(at: $0).trimmingCharacters(in: .newlines) }
        try writeText(texts.joined(separator: "\n\n") + "\n", to: first)
        for url in urls.dropFirst() { try trash(url) }
    }

    // MARK: Métadonnées

    func readMeta(_ directory: URL) -> FolderMeta {
        let url = directory.appendingPathComponent(Self.metaName)
        guard let data = try? Data(contentsOf: url),
              let meta = try? JSONDecoder.feuillet.decode(FolderMeta.self, from: data) else {
            return FolderMeta()
        }
        return meta
    }

    func writeMeta(_ meta: FolderMeta, in directory: URL) throws {
        let data = try JSONEncoder.feuillet.encode(meta)
        try data.write(to: directory.appendingPathComponent(Self.metaName), options: .atomic)
    }

    private func mutateMeta(in directory: URL, _ body: (inout FolderMeta) -> Void) throws {
        var meta = readMeta(directory)
        body(&meta)
        try writeMeta(meta, in: directory)
    }

    private func mutateItem(at url: URL, _ body: (inout ItemMeta) -> Void) throws {
        let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        try mutateMeta(in: url.deletingLastPathComponent()) { meta in
            if let i = meta.items.firstIndex(where: { $0.name == name }) { body(&meta.items[i]) }
        }
    }

    private func uniqueName(stem: String, ext: String?, in directory: URL) -> String {
        func make(_ s: String) -> String { ext.map { "\(s).\($0)" } ?? s }
        var candidate = make(stem)
        var n = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = make("\(stem) \(n)")
            n += 1
        }
        return candidate
    }
}

public enum LibraryError: LocalizedError {
    case unknownItem(String)
    case zipFailed(Int32)
    case unzipFailed(Int32)
    case backupInsideLibrary
    case restoreTargetExists(String)
    case encryptionFailed(Int32)
    case encryptionUnavailable
    case wrongPassphrase

    public var errorDescription: String? {
        switch self {
        case .unknownItem(let name): return String(localized: "Élément introuvable dans la bibliothèque : \(name)")
        case .zipFailed(let code): return String(localized: "La création de l'archive a échoué (zip, code \(code)).")
        case .unzipFailed(let code): return String(localized: "L'archive n'a pas pu être ouverte (unzip, code \(code)).")
        case .backupInsideLibrary: return String(localized: "Le dossier de sauvegarde ne peut pas se trouver dans la bibliothèque elle-même.")
        case .restoreTargetExists(let name): return String(localized: "Un dossier « \(name) » existe déjà.")
        case .encryptionFailed(let code): return String(localized: "Le chiffrement de la sauvegarde a échoué (hdiutil, code \(code)).")
        case .encryptionUnavailable: return String(localized: "Les sauvegardes chiffrées ne sont disponibles que sur macOS.")
        case .wrongPassphrase: return String(localized: "Phrase secrète incorrecte, ou sauvegarde illisible.")
        }
    }
}

// MARK: - Sauvegardes

public struct LibraryBackup: Identifiable, Hashable, Sendable {
    public let url: URL
    public let date: Date
    public let bytes: Int
    /// Image disque chiffrée (.dmg) plutôt qu'archive zip en clair.
    public let isEncrypted: Bool
    public var id: URL { url }
}

/// Sauvegardes de la bibliothèque : un fichier daté par sauvegarde, dans un dossier au choix
/// (iCloud Drive par défaut). Il contient tout : textes, ordre, objectifs, versions, journal.
///
/// - Sans phrase secrète : une archive `.zip`.
/// - Avec phrase secrète : une image disque `.dmg` chiffrée en AES-256 par macOS (`hdiutil`).
///   Elle s'ouvre d'un double-clic dans le Finder avec la phrase, même sans Feuillet.
public enum BackupStore {
    static let prefix = "Feuillet-"

    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }

    /// Les sauvegardes présentes dans le dossier, la plus récente en premier.
    public static func list(in folder: URL) -> [LibraryBackup] {
        let fm = FileManager.default
        let formatter = formatter()
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        var result: [LibraryBackup] = []
        for name in names where name.hasPrefix(prefix) && (name.hasSuffix(".zip") || name.hasSuffix(".dmg")) {
            let stamp = String(name.dropFirst(prefix.count).prefix(17))
            guard let date = formatter.date(from: stamp) else { continue }
            let url = folder.appendingPathComponent(name)
            let bytes = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
            result.append(LibraryBackup(url: url, date: date, bytes: bytes, isEncrypted: name.hasSuffix(".dmg")))
        }
        return result.sorted { $0.date > $1.date }
    }

    /// Date de la modification la plus récente dans la bibliothèque (fichiers cachés compris).
    public static func latestChange(in library: URL) -> Date? {
        guard let enumerator = FileManager.default.enumerator(at: library, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else { return nil }
        var latest: Date?
        for case let url as URL in enumerator {
            guard url.lastPathComponent != ".DS_Store",
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true, let date = values.contentModificationDate else { continue }
            if latest == nil || date > latest! { latest = date }
        }
        return latest
    }

    /// Crée une sauvegarde complète, chiffrée si une phrase secrète est fournie.
    @discardableResult
    public static func create(library: URL, in folder: URL, passphrase: String? = nil, now: Date = Date()) throws -> LibraryBackup {
        let fm = FileManager.default
        let libraryPath = library.standardizedFileURL.path
        let folderPath = folder.standardizedFileURL.path
        if folderPath == libraryPath || folderPath.hasPrefix(libraryPath + "/") {
            throw LibraryError.backupInsideLibrary
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        // On prépare le fichier dans le dossier temporaire, puis on le dépose fini : iCloud ne voit jamais de fichier partiel.
        let ext = passphrase == nil ? "zip" : "dmg"
        let temporary = fm.temporaryDirectory.appendingPathComponent("feuillet-backup-\(UUID().uuidString).\(ext)")
        defer { try? fm.removeItem(at: temporary) }
        if let passphrase {
            #if os(macOS)
            let status = try run(
                "/usr/bin/hdiutil",
                ["create", "-srcfolder", library.path, "-volname", "Feuillet", "-format", "UDZO",
                 "-encryption", "AES-256", "-stdinpass", "-quiet", "-ov", temporary.path],
                in: library,
                input: passphrase.precomposedStringWithCanonicalMapping
            )
            guard status == 0 else { throw LibraryError.encryptionFailed(status) }
            #else
            _ = passphrase
            throw LibraryError.encryptionUnavailable
            #endif
        } else {
            let status = try run("/usr/bin/zip", ["-r", "-q", "-X", temporary.path, ".", "-x", "*.DS_Store"], in: library)
            guard status == 0 else { throw LibraryError.zipFailed(status) }
        }

        let stamp = formatter().string(from: now)
        var destination = folder.appendingPathComponent("\(prefix)\(stamp).\(ext)")
        var n = 2
        while fm.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(prefix)\(stamp)-\(n).\(ext)")
            n += 1
        }
        try fm.copyItem(at: temporary, to: destination)
        let bytes = ((try? fm.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.intValue ?? 0
        return LibraryBackup(url: destination, date: formatter().date(from: stamp) ?? now, bytes: bytes, isEncrypted: passphrase != nil)
    }

    /// Sauvegarde seulement si la dernière date d'au moins `minInterval` et que la bibliothèque a changé depuis.
    /// Fait ensuite le ménage. Renvoie nil s'il n'y avait rien à faire.
    @discardableResult
    public static func createIfNeeded(library: URL, in folder: URL, minInterval: TimeInterval, passphrase: String? = nil, now: Date = Date()) throws -> LibraryBackup? {
        if let last = list(in: folder).first {
            if now.timeIntervalSince(last.date) < minInterval { return nil }
            if let changed = latestChange(in: library), changed <= last.date { return nil }
        }
        let backup = try create(library: library, in: folder, passphrase: passphrase, now: now)
        prune(in: folder, now: now)
        return backup
    }

    /// Éclaircit les sauvegardes : toutes pendant 7 jours, puis une par semaine pendant 2 mois, puis une par mois.
    @discardableResult
    public static func prune(in folder: URL, now: Date = Date(), calendar: Calendar = .current) -> Int {
        var seen: Set<String> = []
        var removed = 0
        for backup in list(in: folder) { // récentes d'abord : on garde la plus récente de chaque tranche
            let age = now.timeIntervalSince(backup.date)
            if age < 7 * 86_400 { continue }
            let bucket: String
            if age < 63 * 86_400 {
                let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: backup.date)
                bucket = "s\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
            } else {
                let c = calendar.dateComponents([.year, .month], from: backup.date)
                bucket = "m\(c.year ?? 0)-\(c.month ?? 0)"
            }
            if seen.insert(bucket).inserted { continue }
            if (try? FileManager.default.removeItem(at: backup.url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Restaure une sauvegarde dans un NOUVEAU dossier : la bibliothèque en cours n'est jamais touchée.
    /// Une sauvegarde chiffrée demande sa phrase secrète.
    public static func restore(_ backup: LibraryBackup, to destination: URL, passphrase: String? = nil) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            throw LibraryError.restoreTargetExists(destination.lastPathComponent)
        }
        guard backup.isEncrypted else {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            let status = try run("/usr/bin/unzip", ["-q", backup.url.path, "-d", destination.path], in: destination)
            guard status == 0 else { throw LibraryError.unzipFailed(status) }
            return
        }
        #if os(macOS)
        guard let passphrase else { throw LibraryError.wrongPassphrase }
        // On monte l'image en lecture seule, sans l'afficher dans le Finder, le temps de copier son contenu.
        let mount = fm.temporaryDirectory.appendingPathComponent("feuillet-restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        let status = try run(
            "/usr/bin/hdiutil",
            ["attach", backup.url.path, "-stdinpass", "-nobrowse", "-readonly", "-mountpoint", mount.path, "-quiet"],
            in: mount,
            input: passphrase.precomposedStringWithCanonicalMapping
        )
        guard status == 0 else {
            try? fm.removeItem(at: mount)
            throw LibraryError.wrongPassphrase
        }
        defer {
            _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet", "-force"], in: fm.temporaryDirectory)
            try? fm.removeItem(at: mount)
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let systemItems: Set<String> = [".fseventsd", ".Trashes", ".DS_Store", ".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100"]
        for name in try fm.contentsOfDirectory(atPath: mount.path) where !systemItems.contains(name) {
            try fm.copyItem(at: mount.appendingPathComponent(name), to: destination.appendingPathComponent(name))
        }
        #else
        _ = passphrase
        throw LibraryError.encryptionUnavailable
        #endif
    }

    /// Supprime des sauvegardes (par exemple celles en clair, une fois le chiffrement activé).
    @discardableResult
    public static func delete(_ backups: [LibraryBackup]) -> Int {
        var removed = 0
        for backup in backups where (try? FileManager.default.removeItem(at: backup.url)) != nil { removed += 1 }
        return removed
    }

    /// Lance un outil système. `input` est écrit tel quel sur son entrée standard (la phrase secrète
    /// ne passe ainsi jamais par la ligne de commande).
    private static func run(_ tool: String, _ arguments: [String], in directory: URL, input: String? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        if input != nil { process.standardInput = pipe }
        try process.run()
        if let input {
            try? pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? pipe.fileHandleForWriting.close()
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}

extension JSONEncoder {
    static var feuillet: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var feuillet: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Ce qu'on retient d'une feuille sans avoir à la relire.
struct SheetSummary: Codable, Equatable {
    var size: Int
    /// Date de modification, en secondes depuis la date de référence de Foundation.
    var modified: Double
    var title: String
    var preview: String
    var stats: TextStats

    /// Le JSON arrondit les dates : on tolère une milliseconde d'écart.
    func matches(size: Int, modified date: Date) -> Bool {
        self.size == size && abs(modified - date.timeIntervalSinceReferenceDate) < 0.001
    }
}
