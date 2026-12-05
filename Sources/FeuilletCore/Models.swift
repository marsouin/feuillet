import Foundation

// MARK: - Statistiques de texte

public struct TextStats: Hashable, Codable, Sendable {
    public var words: Int
    /// Signes, espaces compris (hors retours à la ligne).
    public var characters: Int
    public var charactersNoSpaces: Int
    public var sentences: Int
    public var paragraphs: Int

    public static let zero = TextStats(words: 0, characters: 0, charactersNoSpaces: 0, sentences: 0, paragraphs: 0)

    public init(words: Int, characters: Int, charactersNoSpaces: Int, sentences: Int, paragraphs: Int) {
        self.words = words
        self.characters = characters
        self.charactersNoSpaces = charactersNoSpaces
        self.sentences = sentences
        self.paragraphs = paragraphs
    }

    public init(text: String) {
        var words = 0, chars = 0, noSpaces = 0, sentences = 0, paragraphs = 0
        var inWord = false, wordHasAlnum = false
        var lineHasContent = false
        var previousWasTerminator = false

        func closeWord() {
            if inWord && wordHasAlnum { words += 1 }
            inWord = false
            wordHasAlnum = false
        }

        for ch in text {
            if ch.isNewline {
                closeWord()
                if lineHasContent { paragraphs += 1 }
                lineHasContent = false
                if previousWasTerminator { sentences += 1 }
                previousWasTerminator = false
                continue
            }
            chars += 1
            if ch.isWhitespace {
                closeWord()
                if previousWasTerminator { sentences += 1 }
                previousWasTerminator = false
            } else {
                noSpaces += 1
                lineHasContent = true
                inWord = true
                if ch.isLetter || ch.isNumber { wordHasAlnum = true }
                if ch == "." || ch == "!" || ch == "?" || ch == "…" {
                    previousWasTerminator = true
                } else if !(ch == "»" || ch == "\"" || ch == "”" || ch == ")") {
                    previousWasTerminator = false
                }
            }
        }
        closeWord()
        if lineHasContent { paragraphs += 1 }
        if previousWasTerminator { sentences += 1 }

        self.init(words: words, characters: chars, charactersNoSpaces: noSpaces, sentences: sentences, paragraphs: paragraphs)
    }

    /// Temps de lecture silencieuse (~230 mots/minute en français).
    public var readingTime: TimeInterval { Double(words) / 230.0 * 60.0 }

    /// Feuillets d'édition : 1 500 signes espaces compris.
    public var feuillets: Double { Double(characters) / 1500.0 }

    public static func + (a: TextStats, b: TextStats) -> TextStats {
        TextStats(
            words: a.words + b.words,
            characters: a.characters + b.characters,
            charactersNoSpaces: a.charactersNoSpaces + b.charactersNoSpaces,
            sentences: a.sentences + b.sentences,
            paragraphs: a.paragraphs + b.paragraphs
        )
    }
}

// MARK: - Objectifs

public struct Goal: Codable, Hashable, Sendable {
    public enum Unit: String, Codable, CaseIterable, Sendable { case words, characters }
    public enum Mode: String, Codable, CaseIterable, Sendable { case atLeast, atMost }

    public var unit: Unit
    public var mode: Mode
    public var target: Int
    public var deadline: Date?

    public init(unit: Unit = .words, mode: Mode = .atLeast, target: Int = 1000, deadline: Date? = nil) {
        self.unit = unit
        self.mode = mode
        self.target = target
        self.deadline = deadline
    }

    public func value(in stats: TextStats) -> Int {
        unit == .words ? stats.words : stats.characters
    }

    /// 0…1 (peut dépasser 1 : utile pour signaler un plafond dépassé).
    public func progress(for stats: TextStats) -> Double {
        guard target > 0 else { return 0 }
        return Double(value(in: stats)) / Double(target)
    }

    public func isMet(by stats: TextStats) -> Bool {
        let v = value(in: stats)
        return mode == .atLeast ? v >= target : v <= target
    }

    public func remaining(for stats: TextStats) -> Int {
        max(0, target - value(in: stats))
    }

    /// Rythme quotidien nécessaire pour tenir l'échéance (jour courant inclus).
    public func perDay(for stats: TextStats, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard mode == .atLeast, let deadline else { return nil }
        let left = remaining(for: stats)
        guard left > 0 else { return 0 }
        let from = calendar.startOfDay(for: now)
        let to = calendar.startOfDay(for: deadline)
        let days = (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1
        guard days > 0 else { return left }
        return Int((Double(left) / Double(days)).rounded(.up))
    }
}

// MARK: - Métadonnées sur disque (.feuillet.json dans chaque dossier)

struct ItemMeta: Codable, Equatable {
    var id: UUID
    /// Nom du fichier ou du sous-dossier.
    var name: String
    /// Feuille « collée » à la suivante (pas de rupture de chapitre à l'export).
    var glued: Bool = false
    var goal: Goal?
}

struct FolderMeta: Codable, Equatable {
    var items: [ItemMeta] = []
    /// Objectif du groupe lui-même.
    var goal: Goal?
}

// MARK: - Arbre en mémoire

public struct Sheet: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var url: URL
    public var title: String
    public var preview: String
    public var stats: TextStats
    public var modified: Date
    public var glued: Bool
    public var goal: Goal?

    public init(id: UUID, url: URL, title: String, preview: String, stats: TextStats, modified: Date, glued: Bool, goal: Goal?) {
        self.id = id
        self.url = url
        self.title = title
        self.preview = preview
        self.stats = stats
        self.modified = modified
        self.glued = glued
        self.goal = goal
    }
}

public struct SheetGroup: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var url: URL
    public var name: String
    public var goal: Goal?
    public var groups: [SheetGroup]
    public var sheets: [Sheet]

    public init(id: UUID, url: URL, name: String, goal: Goal? = nil, groups: [SheetGroup] = [], sheets: [Sheet] = []) {
        self.id = id
        self.url = url
        self.name = name
        self.goal = goal
        self.groups = groups
        self.sheets = sheets
    }

    /// Pour les listes hiérarchiques (nil = feuille de l'arbre).
    public var subgroups: [SheetGroup]? { groups.isEmpty ? nil : groups }

    /// Toutes les feuilles, sous-groupes compris, dans l'ordre de lecture.
    public var allSheets: [Sheet] {
        sheets + groups.flatMap(\.allSheets)
    }

    public var totalStats: TextStats {
        allSheets.reduce(.zero) { $0 + $1.stats }
    }

    public func findGroup(_ id: UUID) -> SheetGroup? {
        if self.id == id { return self }
        for g in groups {
            if let found = g.findGroup(id) { return found }
        }
        return nil
    }

    public func findSheet(_ id: UUID) -> Sheet? {
        if let s = sheets.first(where: { $0.id == id }) { return s }
        for g in groups {
            if let found = g.findSheet(id) { return found }
        }
        return nil
    }

    /// Groupe qui contient directement la feuille.
    public func parent(ofSheet id: UUID) -> SheetGroup? {
        if sheets.contains(where: { $0.id == id }) { return self }
        for g in groups {
            if let found = g.parent(ofSheet: id) { return found }
        }
        return nil
    }

    @discardableResult
    public mutating func updateSheet(_ id: UUID, _ body: (inout Sheet) -> Void) -> Bool {
        if let i = sheets.firstIndex(where: { $0.id == id }) {
            body(&sheets[i])
            return true
        }
        for i in groups.indices {
            if groups[i].updateSheet(id, body) { return true }
        }
        return false
    }

    /// Liste aplatie des groupes avec leur profondeur (pour les menus « Déplacer vers »).
    public func flattened(depth: Int = 0) -> [(group: SheetGroup, depth: Int)] {
        [(self, depth)] + groups.flatMap { $0.flattened(depth: depth + 1) }
    }
}

// MARK: - Titre / aperçu

public enum SheetText {
    public static var untitled: String { String(localized: "Sans titre") }

    /// Titre = première ligne non vide, sans les marqueurs Markdown.
    public static func title(of text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            let cleaned = clean(String(line))
            if !cleaned.isEmpty { return String(cleaned.prefix(120)) }
        }
        return untitled
    }

    /// Aperçu = la suite du texte après la ligne de titre.
    public static func preview(of text: String, limit: Int = 160) -> String {
        var seenTitle = false
        var parts: [String] = []
        var length = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let cleaned = clean(String(line))
            if cleaned.isEmpty { continue }
            if !seenTitle { seenTitle = true; continue }
            parts.append(cleaned)
            length += cleaned.count + 1
            if length >= limit { break }
        }
        return String(parts.joined(separator: " ").prefix(limit))
    }

    static func clean(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        while let first = s.first, first == "#" || first == ">" {
            s.removeFirst()
        }
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// Nom de fichier lisible dérivé du titre (sans extension).
    public static func fileStem(for title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?*\"<>|#%{}").union(.newlines).union(.controlCharacters)
        var stem = title.unicodeScalars.filter { !forbidden.contains($0) }.map(String.init).joined()
        stem = stem.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while stem.hasPrefix(".") { stem.removeFirst() }
        stem = String(stem.prefix(60)).trimmingCharacters(in: .whitespaces)
        if stem.isEmpty { stem = untitled }
        return stem.precomposedStringWithCanonicalMapping
    }
}
