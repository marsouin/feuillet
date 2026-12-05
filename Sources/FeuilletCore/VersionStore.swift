import Foundation

public struct SheetVersion: Identifiable, Hashable, Sendable {
    /// Nom du fichier d'instantané.
    public let id: String
    public let date: Date
    public var label: String?
    public let words: Int
    public let isManual: Bool
    public let url: URL

    /// Une version nommée ou enregistrée à la main n'est jamais élaguée.
    public var isProtected: Bool { isManual || label != nil }
}

/// Historique par feuille : des instantanés du texte, rangés par identifiant de feuille
/// dans `.feuillet/versions/<id>/`. Les versions survivent donc aux renommages et aux déplacements.
public final class VersionStore {
    private struct Entry: Codable {
        var label: String?
        var words: Int
    }

    private let directory: URL
    private let fm = FileManager.default

    public init(supportDirectory: URL) {
        directory = supportDirectory.appendingPathComponent("versions", isDirectory: true)
    }

    private func folder(for sheetID: UUID) -> URL {
        directory.appendingPathComponent(sheetID.uuidString, isDirectory: true)
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }()

    // MARK: Lecture

    /// Versions d'une feuille, la plus récente en premier.
    public func versions(for sheetID: UUID) -> [SheetVersion] {
        let dir = folder(for: sheetID)
        let index = readIndex(dir)
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        var result: [SheetVersion] = []
        for name in names where name.hasSuffix(".md") {
            let stem = String(name.dropLast(3))
            guard stem.count > 2 else { continue }
            let kind = stem.suffix(2)
            guard kind == "-a" || kind == "-m",
                  let date = Self.stampFormatter.date(from: String(stem.dropLast(2))) else { continue }
            let entry = index[name]
            result.append(SheetVersion(
                id: name,
                date: date,
                label: entry?.label,
                words: entry?.words ?? 0,
                isManual: kind == "-m",
                url: dir.appendingPathComponent(name)
            ))
        }
        return result.sorted { $0.date > $1.date }
    }

    public func text(of version: SheetVersion) throws -> String {
        String(decoding: try Data(contentsOf: version.url), as: UTF8.self)
    }

    // MARK: Écriture

    /// Enregistre un instantané. Renvoie nil si le texte est identique à la dernière version.
    @discardableResult
    public func snapshot(sheetID: UUID, text: String, label: String? = nil, manual: Bool, now: Date = Date()) throws -> SheetVersion? {
        let existing = versions(for: sheetID)
        if let latest = existing.first, (try? self.text(of: latest)) == text {
            // Rien de neuf : on se contente de nommer la dernière version si on nous le demande.
            if let label, !label.isEmpty {
                try setLabel(label, for: latest, sheetID: sheetID)
                var named = latest
                named.label = label
                return named
            }
            return nil
        }
        let dir = folder(for: sheetID)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var date = now
        var name = fileName(for: date, manual: manual)
        while fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            date = date.addingTimeInterval(0.001)
            name = fileName(for: date, manual: manual)
        }
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .atomic)

        let cleanLabel = (label?.isEmpty ?? true) ? nil : label
        let words = TextStats(text: text).words
        var index = readIndex(dir)
        index[name] = Entry(label: cleanLabel, words: words)
        try writeIndex(index, dir)

        return SheetVersion(id: name, date: date, label: cleanLabel, words: words, isManual: manual, url: url)
    }

    /// Instantané automatique : seulement si le dernier date d'au moins `minInterval` secondes.
    @discardableResult
    public func autoSnapshotIfNeeded(sheetID: UUID, text: String, minInterval: TimeInterval, now: Date = Date()) throws -> SheetVersion? {
        if let latest = versions(for: sheetID).first, now.timeIntervalSince(latest.date) < minInterval {
            return nil
        }
        return try snapshot(sheetID: sheetID, text: text, manual: false, now: now)
    }

    public func setLabel(_ label: String?, for version: SheetVersion, sheetID: UUID) throws {
        let dir = folder(for: sheetID)
        var index = readIndex(dir)
        var entry = index[version.id] ?? Entry(label: nil, words: version.words)
        entry.label = (label?.isEmpty ?? true) ? nil : label
        index[version.id] = entry
        try writeIndex(index, dir)
    }

    public func delete(_ version: SheetVersion, sheetID: UUID) throws {
        try fm.removeItem(at: version.url)
        let dir = folder(for: sheetID)
        var index = readIndex(dir)
        index[version.id] = nil
        try writeIndex(index, dir)
    }

    // MARK: Élagage

    /// Éclaircit les versions automatiques :
    /// tout pendant 24 h, puis une par heure pendant 7 jours, une par jour pendant 30 jours, une par semaine ensuite.
    /// Renvoie le nombre de versions supprimées.
    @discardableResult
    public func prune(sheetID: UUID, now: Date = Date()) -> Int {
        let all = versions(for: sheetID) // récentes d'abord : on garde la plus récente de chaque tranche
        var seenBuckets: Set<String> = []
        var removed = 0
        for version in all {
            let age = now.timeIntervalSince(version.date)
            let bucket: String
            switch age {
            case ..<86_400:
                continue
            case ..<(7 * 86_400):
                bucket = "h\(Int(version.date.timeIntervalSince1970 / 3600))"
            case ..<(30 * 86_400):
                bucket = "d\(Int(version.date.timeIntervalSince1970 / 86_400))"
            default:
                bucket = "w\(Int(version.date.timeIntervalSince1970 / (7 * 86_400)))"
            }
            if version.isProtected { continue }
            if seenBuckets.insert(bucket).inserted { continue }
            if (try? delete(version, sheetID: sheetID)) != nil { removed += 1 }
        }
        return removed
    }

    // MARK: Index

    private func fileName(for date: Date, manual: Bool) -> String {
        Self.stampFormatter.string(from: date) + (manual ? "-m" : "-a") + ".md"
    }

    private func readIndex(_ dir: URL) -> [String: Entry] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
              let index = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return index
    }

    private func writeIndex(_ index: [String: Entry], _ dir: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(index).write(to: dir.appendingPathComponent("index.json"), options: .atomic)
    }
}

// MARK: - Comparaison

public struct DiffToken: Hashable, Sendable {
    public enum Kind: Sendable { case same, added, removed }
    public let kind: Kind
    public let text: String
}

public enum DiffBlock: Hashable, Sendable {
    /// Paragraphe inchangé.
    case same(String)
    /// Paragraphe modifié, ajouté ou supprimé, détaillé mot à mot.
    case changed([DiffToken])
}

public enum TextDiff {
    /// Compare deux textes paragraphe par paragraphe, puis mot à mot dans les paragraphes modifiés.
    public static func blocks(old: String, new: String) -> [DiffBlock] {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        let (removed, inserted) = changes(from: a, to: b)

        var result: [DiffBlock] = []
        var pendingRemoved: [String] = []
        var pendingAdded: [String] = []

        func flush() {
            let pairs = min(pendingRemoved.count, pendingAdded.count)
            for k in 0..<pairs {
                result.append(.changed(wordTokens(old: pendingRemoved[k], new: pendingAdded[k])))
            }
            for line in pendingRemoved.dropFirst(pairs) { result.append(.changed([DiffToken(kind: .removed, text: line)])) }
            for line in pendingAdded.dropFirst(pairs) { result.append(.changed([DiffToken(kind: .added, text: line)])) }
            pendingRemoved.removeAll()
            pendingAdded.removeAll()
        }

        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                pendingRemoved.append(a[i]); i += 1
            } else if j < b.count, inserted.contains(j) {
                pendingAdded.append(b[j]); j += 1
            } else if i < a.count, j < b.count {
                flush()
                result.append(.same(b[j])); i += 1; j += 1
            } else {
                break
            }
        }
        flush()
        return result
    }

    static func wordTokens(old: String, new: String) -> [DiffToken] {
        let a = tokenize(old), b = tokenize(new)
        let (removed, inserted) = changes(from: a, to: b)
        var tokens: [DiffToken] = []

        func append(_ kind: DiffToken.Kind, _ text: String) {
            if let last = tokens.last, last.kind == kind {
                tokens[tokens.count - 1] = DiffToken(kind: kind, text: last.text + text)
            } else {
                tokens.append(DiffToken(kind: kind, text: text))
            }
        }

        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                append(.removed, a[i]); i += 1
            } else if j < b.count, inserted.contains(j) {
                append(.added, b[j]); j += 1
            } else if i < a.count, j < b.count {
                append(.same, b[j]); i += 1; j += 1
            } else {
                break
            }
        }
        return tokens
    }

    /// Découpe en mots et en blancs, sans rien perdre.
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsSpace: Bool?
        for ch in text {
            let isSpace = ch.isWhitespace
            if currentIsSpace != nil && isSpace != currentIsSpace {
                tokens.append(current)
                current = ""
            }
            current.append(ch)
            currentIsSpace = isSpace
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func changes(from a: [String], to b: [String]) -> (removed: Set<Int>, inserted: Set<Int>) {
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return (removed, inserted)
    }
}

// MARK: - Affichage d'une comparaison

public extension DiffBlock {
    /// Tous les fragments du paragraphe, dans l'ordre.
    var tokens: [DiffToken] {
        switch self {
        case .same(let text): return [DiffToken(kind: .same, text: text)]
        case .changed(let tokens): return tokens
        }
    }

    /// Le paragraphe tel qu'il était (sans les ajouts).
    var oldTokens: [DiffToken] { tokens.filter { $0.kind != .added } }

    /// Le paragraphe tel qu'il est devenu (sans les suppressions).
    var newTokens: [DiffToken] { tokens.filter { $0.kind != .removed } }

    /// Ligne vide, ou qui ne contient que des blancs : rien à montrer.
    var isBlank: Bool {
        tokens.allSatisfy { $0.text.allSatisfy(\.isWhitespace) }
    }

    /// Paragraphe modifié, ajouté ou supprimé, avec quelque chose à montrer.
    var isChange: Bool {
        if case .changed = self { return !isBlank }
        return false
    }
}

/// Une ligne de l'affichage d'une comparaison.
public enum DiffItem: Hashable, Sendable {
    case block(DiffBlock)
    /// Paragraphes inchangés repliés : leur nombre.
    case unchanged(Int)
}

/// Le bilan chiffré d'une comparaison.
public struct DiffSummary: Hashable, Sendable {
    public var addedWords = 0
    public var removedWords = 0
    public var changedParagraphs = 0

    public init() {}
}

public extension TextDiff {
    /// Les paragraphes à afficher, sans les lignes vides.
    /// Avec `context`, ne garde que les paragraphes modifiés et ce nombre de voisins inchangés ;
    /// les autres sont repliés en `.unchanged`.
    static func items(_ blocks: [DiffBlock], context: Int? = nil) -> [DiffItem] {
        let visible = blocks.filter { !$0.isBlank }
        guard let context else { return visible.map(DiffItem.block) }

        var keep = Array(repeating: false, count: visible.count)
        for (index, block) in visible.enumerated() where block.isChange {
            let lower = max(0, index - max(0, context))
            let upper = min(visible.count - 1, index + max(0, context))
            for neighbour in lower...upper { keep[neighbour] = true }
        }

        var result: [DiffItem] = []
        var hidden = 0
        for (index, block) in visible.enumerated() {
            if keep[index] {
                if hidden > 0 {
                    result.append(.unchanged(hidden))
                    hidden = 0
                }
                result.append(.block(block))
            } else {
                hidden += 1
            }
        }
        if hidden > 0 { result.append(.unchanged(hidden)) }
        return result
    }

    static func summary(_ blocks: [DiffBlock]) -> DiffSummary {
        var summary = DiffSummary()
        for block in blocks where block.isChange {
            summary.changedParagraphs += 1
            for token in block.tokens {
                switch token.kind {
                case .same: break
                case .added: summary.addedWords += TextStats(text: token.text).words
                case .removed: summary.removedWords += TextStats(text: token.text).words
                }
            }
        }
        return summary
    }
}
