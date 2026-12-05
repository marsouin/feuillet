import Foundation

/// Recherche pour la palette ⌘P : correspondance floue sur les titres, et passages du texte.
/// Insensible à la casse et aux accents (« ete » trouve « Été »).
public enum Search {
    /// Forme de comparaison : minuscules, sans accents.
    public static func fold(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    /// Score d'une correspondance floue (les lettres de la requête apparaissent dans l'ordre), ou nil.
    /// Plus le score est haut, meilleure est la correspondance : texte d'un seul tenant, début de mot,
    /// début du titre, titre court.
    public static func fuzzyScore(_ query: String, in candidate: String) -> Int? {
        let q = Array(fold(query).filter { !$0.isWhitespace })
        guard !q.isEmpty else { return 0 }
        let c = Array(fold(candidate))
        var score = 0
        var qi = 0
        var previous = -2
        for (ci, ch) in c.enumerated() where qi < q.count && ch == q[qi] {
            score += 1
            if ci == previous + 1 { score += 5 }
            if ci == 0 { score += 8 } else if !c[ci - 1].isLetter && !c[ci - 1].isNumber { score += 6 }
            previous = ci
            qi += 1
        }
        guard qi == q.count else { return nil }
        let folded = fold(candidate)
        let needle = fold(query).trimmingCharacters(in: .whitespaces)
        if folded.hasPrefix(needle) { score += 30 } else if folded.contains(needle) { score += 15 }
        return score * 10 - min(c.count, 60) / 6
    }

    /// Un passage trouvé dans un texte.
    public struct Passage: Hashable, Sendable {
        /// Position de l'occurrence dans le texte (unités UTF-16).
        public let location: Int
        /// Extrait autour de l'occurrence, sur une ligne.
        public let snippet: String
    }

    /// Les premières occurrences de `query` dans `text`, avec un extrait autour de chacune.
    public static func passages(of query: String, in text: String, limit: Int = 3) -> [Passage] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        let ns = text as NSString
        var result: [Passage] = []
        var searchRange = NSRange(location: 0, length: ns.length)
        while result.count < limit {
            let found = ns.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange)
            guard found.location != NSNotFound else { break }
            let start = max(0, found.location - 40)
            let end = min(ns.length, NSMaxRange(found) + 60)
            var snippet = ns.substring(with: NSRange(location: start, length: end - start))
                .components(separatedBy: .newlines).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            if start > 0 { snippet = "…" + snippet }
            if end < ns.length { snippet += "…" }
            result.append(Passage(location: found.location, snippet: snippet))
            searchRange = NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found))
        }
        return result
    }
}
