import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Markdown → HTML via cmark-gfm (CommonMark + tableaux, barré, cases à cocher, notes de bas de page).
public enum MarkdownRenderer {
    // Valeurs des options cmark (cmark-gfm.h).
    private static let optSmart: Int32 = 1 << 10
    private static let optFootnotes: Int32 = 1 << 13
    private static let optUnsafe: Int32 = 1 << 17

    /// - Parameters:
    ///   - smart: apostrophes et guillemets typographiques, tirets, points de suspension.
    ///   - allowHTML: laisse passer le HTML brut du texte (à couper pour l'ePub, qui exige du XHTML valide).
    public static func html(from markdown: String, smart: Bool = true, allowHTML: Bool = true) -> String {
        cmark_gfm_core_extensions_ensure_registered()

        var options: Int32 = optFootnotes
        if smart { options |= optSmart }
        if allowHTML { options |= optUnsafe }

        guard let parser = cmark_parser_new(options) else { return "" }
        defer { cmark_parser_free(parser) }

        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }

        let utf8 = Array(markdown.utf8)
        utf8.withUnsafeBufferPointer { buffer in
            buffer.baseAddress?.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                cmark_parser_feed(parser, pointer, buffer.count)
            }
        }

        guard let document = cmark_parser_finish(parser) else { return "" }
        defer { cmark_node_free(document) }

        guard let rendered = cmark_render_html(document, options, cmark_parser_get_syntax_extensions(parser)) else { return "" }
        defer { free(rendered) }
        return String(cString: rendered)
    }

    /// Variante XHTML stricte pour l'ePub : pas de HTML brut, pas d'attributs sans valeur.
    public static func xhtml(from markdown: String, smart: Bool = true) -> String {
        let html = html(from: markdown, smart: smart, allowHTML: false)
        return html.replacingOccurrences(
            of: #"\sdata-footnote(s|-ref|-backref)(?=[\s>])"#,
            with: "",
            options: .regularExpression
        )
    }

    /// Retire les commentaires : lignes `%% …` et notes en ligne `++…++`.
    /// Ils restent dans l'éditeur, jamais dans l'export.
    public static func strippingComments(_ markdown: String) -> String {
        var inFence = false
        var kept: [Substring] = []
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle() }
            if !inFence && trimmed.hasPrefix("%%") { continue }
            kept.append(line)
        }
        return replacingInline(in: kept.joined(separator: "\n"), pattern: inlineCommentPattern, template: "")
    }

    /// Retire l'en-tête YAML d'un fichier (`---` … `---` en toute première ligne), comme en écrivent Obsidian
    /// ou les générateurs de sites. Une feuille qui commence par un filet (`---` puis du texte) n'est pas touchée.
    public static func strippingFrontmatter(_ markdown: String) -> String {
        // `isNewline` : en Swift, « \r\n » est un seul caractère, qu'un découpage sur « \n » ne voit pas.
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        func isFence(_ line: Substring, closing: Bool) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed == "---" || (closing && trimmed == "...")
        }
        guard lines.count > 2, isFence(lines[0], closing: false), lines[1].contains(":") else { return markdown }
        for index in 1..<lines.count where isFence(lines[index], closing: true) {
            return lines[(index + 1)...].joined(separator: "\n")
        }
        return markdown
    }

    /// Remplace les marques de surlignage `::texte::` par `open` + texte + `close`.
    public static func replacingHighlights(in markdown: String, open: String, close: String) -> String {
        let template = NSRegularExpression.escapedTemplate(for: open) + "$1" + NSRegularExpression.escapedTemplate(for: close)
        return replacingInline(in: markdown, pattern: highlightPattern, template: template)
    }

    // Motifs constants : une erreur ici est une faute de programmation.
    private static let inlineCommentPattern = try! NSRegularExpression(pattern: #" ?\+\+(?=\S)(.+?)(?<=\S)\+\+"#)
    private static let highlightPattern = try! NSRegularExpression(pattern: #"::(?=\S)(.+?)(?<=\S)::"#)
    private static let codeSpanPattern = try! NSRegularExpression(pattern: #"(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)

    /// Applique un remplacement ligne par ligne, sans toucher aux blocs de code ni au code en ligne.
    static func replacingInline(in markdown: String, pattern: NSRegularExpression, template: String) -> String {
        var inFence = false
        var out: [String] = []
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                out.append(String(line))
                continue
            }
            if inFence {
                out.append(String(line))
                continue
            }
            let text = String(line)
            let full = NSRange(location: 0, length: (text as NSString).length)
            let matches = pattern.matches(in: text, options: [], range: full)
            guard !matches.isEmpty else {
                out.append(text)
                continue
            }
            let code = codeSpanPattern.matches(in: text, options: [], range: full).map(\.range)
            let result = NSMutableString(string: text)
            for match in matches.reversed() where !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
                let replacement = pattern.replacementString(for: match, in: text, offset: 0, template: template)
                result.replaceCharacters(in: match.range, with: replacement)
            }
            out.append(result as String)
        }
        return out.joined(separator: "\n")
    }

    /// Espaces insécables à la française : fine avant ; ! ? et insécable avant : » et après «.
    /// Les blocs de code sont laissés tels quels.
    public static func frenchSpacing(_ markdown: String) -> String {
        let narrow = "\u{202F}", nbsp = "\u{00A0}"
        var inFence = false
        var out: [String] = []
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                out.append(String(line))
                continue
            }
            // Code indenté et lignes de tableau (« | :--- | ») : on n'y touche pas.
            if inFence || line.hasPrefix("    ") || line.hasPrefix("\t") || trimmed.hasPrefix("|") {
                out.append(String(line))
                continue
            }
            var s = String(line)
            for mark in [";", "!", "?"] {
                s = s.replacingOccurrences(of: " \(mark)", with: "\(narrow)\(mark)")
            }
            s = s.replacingOccurrences(of: "\(narrow)![", with: " ![") // une image n'est pas une exclamation
            s = s.replacingOccurrences(of: " :", with: "\(nbsp):")
            s = s.replacingOccurrences(of: " »", with: "\(nbsp)»")
            s = s.replacingOccurrences(of: "« ", with: "«\(nbsp)")
            out.append(s)
        }
        return out.joined(separator: "\n")
    }
}
