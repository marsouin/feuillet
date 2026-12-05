import Foundation

public enum MarkdownStyle: Hashable, Sendable {
    case heading(Int)
    case bold
    case italic
    case strikethrough
    case code
    case codeBlock
    case quote
    case link
    case linkURL
    case listMarker
    case rule
    case comment
    /// Passage surligné : `::texte::`.
    case highlight
    /// Commentaire au fil du texte : `++note++` (jamais exporté).
    case inlineComment
    /// Les caractères de balisage eux-mêmes (#, **, `, >…) : affichés en retrait.
    case markup
}

/// Un titre du texte : niveau (1 à 6), intitulé sans les dièses, position de sa ligne.
public struct Heading: Hashable, Sendable {
    public let level: Int
    public let title: String
    public let location: Int
}

public struct StyleSpan: Hashable, Sendable {
    public let range: NSRange
    public let style: MarkdownStyle
}

/// Analyse légère du Markdown pour la coloration de l'éditeur (pas pour l'export, qui passe par cmark).
/// Les spans sont renvoyés dans l'ordre d'application : les derniers l'emportent.
public enum MarkdownHighlighter {
    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Les motifs sont des constantes : une erreur ici est une faute de programmation.
        try! NSRegularExpression(pattern: pattern, options: [])
    }

    private static let heading = regex(#"^(#{1,6})[ \t]+\S.*$"#)
    private static let fence = regex(#"^[ \t]{0,3}(```|~~~)"#)
    private static let quote = regex(#"^[ \t]{0,3}(>+)[ \t]?"#)
    private static let list = regex(#"^[ \t]*([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+)?"#)
    private static let rule = regex(#"^[ \t]{0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#)
    private static let comment = regex(#"^[ \t]*%%.*$"#)
    private static let inlineCode = regex(#"(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    private static let bold = regex(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = regex(#"(?<![\*\w\\])([*_])(?![\s*_])(.+?)(?<![\s*_\\])\1(?![\*\w])"#)
    private static let strike = regex(#"(~~)(?=\S)(.+?)(?<=\S)\1"#)
    private static let link = regex(#"(!?\[)([^\]\n]+)(\]\()([^)\n]*)(\))"#)
    private static let htmlComment = regex(#"<!--.*?-->"#)
    private static let highlight = regex(#"(::)(?=\S)(.+?)(?<=\S)\1"#)
    private static let inlineComment = regex(#"(\+\+)(?=\S)(.+?)(?<=\S)\1"#)

    private static let fenceLine = try! NSRegularExpression(pattern: #"^[ \t]{0,3}(```|~~~)"#, options: [.anchorsMatchLines])

    /// Début des lignes de clôture de bloc de code (``` ou ~~~), dans l'ordre.
    public static func fenceLocations(in text: NSString) -> [Int] {
        // Raccourci : la plupart des textes n'ont aucun bloc de code.
        guard text.range(of: "```").location != NSNotFound || text.range(of: "~~~").location != NSNotFound else { return [] }
        return fenceLine.matches(in: text as String, options: [], range: NSRange(location: 0, length: text.length))
            .map(\.range.location)
    }

    /// La zone à recolorer après une modification, en paragraphes entiers.
    ///
    /// D'habitude le paragraphe touché suffit. Dans un bloc de code, c'est le bloc entier (le paragraphe seul
    /// serait pris pour du texte). Si les clôtures ont changé (ajoutée, retirée, modifiée), tout ce qui suit
    /// peut changer de sens : on recolore jusqu'à la fin.
    ///
    /// - Parameter previousFences: nombre de clôtures avant la modification (nil : inconnu).
    /// - Returns: la zone, et le nombre de clôtures à retenir pour la prochaine fois.
    public static func restyleRange(in text: NSString, edited: NSRange, previousFences: Int?) -> (range: NSRange, fences: Int) {
        let paragraph = text.paragraphRange(for: edited)
        let fences = fenceLocations(in: text)
        if fences.isEmpty { return (paragraph, 0) }
        let structureChanged = previousFences != fences.count || fences.contains { NSLocationInRange($0, paragraph) }
        if structureChanged {
            return (NSRange(location: paragraph.location, length: text.length - paragraph.location), fences.count)
        }
        // Les clôtures vont par paires ; une clôture ouverte sans fin court jusqu'au bout du texte.
        var index = 0
        while index < fences.count {
            let open = fences[index]
            let end = index + 1 < fences.count ? NSMaxRange(text.lineRange(for: NSRange(location: fences[index + 1], length: 0))) : text.length
            let block = NSRange(location: open, length: end - open)
            if NSIntersectionRange(block, paragraph).length > 0 || NSLocationInRange(paragraph.location, block) {
                return (NSUnionRange(block, paragraph), fences.count)
            }
            index += 2
        }
        return (paragraph, fences.count)
    }

    /// Les titres du texte (`#` à `######`), hors blocs de code, pour le plan de la feuille.
    public static func headings(in text: String) -> [Heading] {
        let ns = text as NSString
        let fences = fenceLocations(in: ns)
        var result: [Heading] = []
        var fenceIndex = 0
        var inFence = false
        var location = 0
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(lineRange)
            if fenceIndex < fences.count, fences[fenceIndex] == lineRange.location {
                inFence.toggle()
                fenceIndex += 1
                continue
            }
            guard !inFence, ns.character(at: lineRange.location) == 0x23 /* # */ else { continue }
            let line = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
            guard heading.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length)) != nil else { continue }
            let level = line.prefix { $0 == "#" }.count
            let title = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces)
            result.append(Heading(level: level, title: title, location: lineRange.location))
        }
        return result
    }

    public static func spans(in text: String) -> [StyleSpan] {
        let ns = text as NSString
        var spans: [StyleSpan] = []
        var inFence = false
        var location = 0

        while location < ns.length {
            let fullLine = ns.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(fullLine)

            // Ligne sans son retour chariot.
            var line = fullLine
            while line.length > 0 {
                let last = ns.character(at: NSMaxRange(line) - 1)
                if last == 0x0A || last == 0x0D || last == 0x2028 || last == 0x2029 { line.length -= 1 } else { break }
            }
            guard line.length > 0 else { continue }

            if fence.firstMatch(in: text, options: [], range: line) != nil {
                spans.append(StyleSpan(range: line, style: .codeBlock))
                spans.append(StyleSpan(range: line, style: .markup))
                inFence.toggle()
                continue
            }
            if inFence {
                spans.append(StyleSpan(range: line, style: .codeBlock))
                continue
            }
            if comment.firstMatch(in: text, options: [], range: line) != nil {
                spans.append(StyleSpan(range: line, style: .comment))
                continue
            }
            if rule.firstMatch(in: text, options: [], range: line) != nil {
                spans.append(StyleSpan(range: line, style: .rule))
                continue
            }

            if let m = heading.firstMatch(in: text, options: [], range: line) {
                let hashes = m.range(at: 1)
                spans.append(StyleSpan(range: line, style: .heading(hashes.length)))
                spans.append(StyleSpan(range: hashes, style: .markup))
                // Les blancs entre les # et le titre font partie du balisage.
                var gap = NSRange(location: NSMaxRange(hashes), length: 0)
                while NSMaxRange(gap) < NSMaxRange(line), [0x20, 0x09].contains(ns.character(at: NSMaxRange(gap))) { gap.length += 1 }
                if gap.length > 0 { spans.append(StyleSpan(range: gap, style: .markup)) }
            } else if let m = quote.firstMatch(in: text, options: [], range: line) {
                spans.append(StyleSpan(range: line, style: .quote))
                spans.append(StyleSpan(range: m.range(at: 1), style: .markup))
                let gap = NSRange(location: NSMaxRange(m.range(at: 1)), length: NSMaxRange(m.range) - NSMaxRange(m.range(at: 1)))
                if gap.length > 0 { spans.append(StyleSpan(range: gap, style: .markup)) }
            } else if let m = list.firstMatch(in: text, options: [], range: line) {
                spans.append(StyleSpan(range: m.range, style: .listMarker))
            }

            inlineSpans(in: text, line: line, into: &spans)
        }
        return spans
    }

    private static func inlineSpans(in text: String, line: NSRange, into spans: inout [StyleSpan]) {
        // Le code en ligne masque le reste : rien n'est stylé à l'intérieur.
        var codeRanges: [NSRange] = []
        for m in inlineCode.matches(in: text, options: [], range: line) {
            codeRanges.append(m.range)
        }
        func insideCode(_ range: NSRange) -> Bool {
            codeRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }

        for m in bold.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range(at: 2), style: .bold))
            spans.append(StyleSpan(range: m.range(at: 1), style: .markup))
            spans.append(StyleSpan(range: NSRange(location: NSMaxRange(m.range) - m.range(at: 1).length, length: m.range(at: 1).length), style: .markup))
        }
        for m in italic.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range(at: 2), style: .italic))
            spans.append(StyleSpan(range: m.range(at: 1), style: .markup))
            spans.append(StyleSpan(range: NSRange(location: NSMaxRange(m.range) - 1, length: 1), style: .markup))
        }
        for m in strike.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range(at: 2), style: .strikethrough))
            spans.append(StyleSpan(range: m.range(at: 1), style: .markup))
            spans.append(StyleSpan(range: NSRange(location: NSMaxRange(m.range) - 2, length: 2), style: .markup))
        }
        for m in link.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range(at: 2), style: .link))
            spans.append(StyleSpan(range: m.range(at: 4), style: .linkURL))
            spans.append(StyleSpan(range: m.range(at: 1), style: .markup))
            spans.append(StyleSpan(range: m.range(at: 3), style: .markup))
            spans.append(StyleSpan(range: m.range(at: 5), style: .markup))
        }
        for m in highlight.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range(at: 2), style: .highlight))
            spans.append(StyleSpan(range: m.range(at: 1), style: .markup))
            spans.append(StyleSpan(range: NSRange(location: NSMaxRange(m.range) - 2, length: 2), style: .markup))
        }
        for m in htmlComment.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range, style: .comment))
        }
        // En dernier : un commentaire l'emporte sur ce qu'il contient.
        for m in inlineComment.matches(in: text, options: [], range: line) where !insideCode(m.range) {
            spans.append(StyleSpan(range: m.range, style: .inlineComment))
        }
        for m in inlineCode.matches(in: text, options: [], range: line) {
            spans.append(StyleSpan(range: m.range, style: .code))
            let ticks = m.range(at: 1).length
            spans.append(StyleSpan(range: NSRange(location: m.range.location, length: ticks), style: .markup))
            spans.append(StyleSpan(range: NSRange(location: NSMaxRange(m.range) - ticks, length: ticks), style: .markup))
        }
    }
}
