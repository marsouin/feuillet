import Foundation

public struct DayCount: Identifiable, Hashable, Sendable {
    public let day: Date
    public let words: Int
    public var id: Date { day }
}

/// Journal d'écriture : mots nets écrits par jour, toutes feuilles confondues.
/// Stocké dans `.feuillet/journal.json`.
public final class WritingLog {
    private struct Storage: Codable {
        var days: [String: Int] = [:]
        /// Dernier nombre de mots connu par feuille (sert à calculer le delta à chaque enregistrement).
        var counts: [String: Int] = [:]
    }

    private let url: URL
    private var storage: Storage
    private let calendar: Calendar

    public init(supportDirectory: URL, calendar: Calendar = .current) {
        url = supportDirectory.appendingPathComponent("journal.json")
        self.calendar = calendar
        if let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode(Storage.self, from: data) {
            storage = stored
        } else {
            storage = Storage()
        }
    }

    private func key(for date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func hasBaseline(for sheetID: UUID) -> Bool {
        storage.counts[sheetID.uuidString] != nil
    }

    /// Point de départ d'une feuille (texte importé, feuille dupliquée…) : ne compte pas comme des mots écrits.
    public func setBaseline(_ words: Int, for sheetID: UUID) {
        storage.counts[sheetID.uuidString] = words
        save()
    }

    public func forget(_ sheetID: UUID) {
        storage.counts[sheetID.uuidString] = nil
        save()
    }

    /// À appeler à chaque enregistrement d'une feuille. Renvoie le delta ajouté au jour courant.
    @discardableResult
    public func record(sheetID: UUID, words: Int, now: Date = Date()) -> Int {
        let id = sheetID.uuidString
        guard let previous = storage.counts[id] else {
            storage.counts[id] = words
            save()
            return 0
        }
        let delta = words - previous
        guard delta != 0 else { return 0 }
        storage.counts[id] = words
        storage.days[key(for: now), default: 0] += delta
        save()
        return delta
    }

    public func words(on date: Date = Date()) -> Int {
        storage.days[key(for: date)] ?? 0
    }

    /// Les `count` derniers jours, du plus ancien au plus récent (aujourd'hui inclus).
    public func lastDays(_ count: Int, now: Date = Date()) -> [DayCount] {
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DayCount(day: day, words: storage.days[key(for: day)] ?? 0)
        }
    }

    /// Nombre de jours consécutifs avec des mots écrits (aujourd'hui peut encore être vide).
    public func streak(now: Date = Date()) -> Int {
        let today = calendar.startOfDay(for: now)
        var count = 0
        var offset = 0
        while offset < 3650 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { break }
            if (storage.days[key(for: day)] ?? 0) > 0 {
                count += 1
            } else if offset > 0 {
                break
            }
            offset += 1
        }
        return count
    }

    private func save() {
        if let data = try? JSONEncoder().encode(storage) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
