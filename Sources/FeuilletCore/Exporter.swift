import Foundation

public struct ExportChapter: Hashable, Sendable {
    public var title: String
    public var markdown: String

    public init(title: String, markdown: String) {
        self.title = title
        self.markdown = markdown
    }
}

public struct ExportDocument: Hashable, Sendable {
    public var title: String
    public var author: String
    public var language: String
    public var chapters: [ExportChapter]
    public var includeTitlePage: Bool
    public var frenchTypography: Bool
    /// Garde le surlignage (`::texte::`) dans le document exporté ; sinon seules les marques sont retirées.
    public var keepHighlights: Bool

    public init(title: String, author: String = "", language: String = "fr", chapters: [ExportChapter], includeTitlePage: Bool = false, frenchTypography: Bool = true, keepHighlights: Bool = true) {
        self.title = title
        self.author = author
        self.language = language
        self.chapters = chapters
        self.includeTitlePage = includeTitlePage
        self.frenchTypography = frenchTypography
        self.keepHighlights = keepHighlights
    }
}

public struct ExportTheme: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let summary: String
    let css: String

    public static let roman = ExportTheme(id: "roman", name: String(localized: "Roman"), summary: String(localized: "Sérif, justifié, alinéas : la page d'un livre."), css: """
    body { font-family: "Iowan Old Style", "Palatino", "Hoefler Text", Georgia, serif; font-size: 11.5pt; line-height: 1.5; text-align: justify; hyphens: auto; -webkit-hyphens: auto; }
    p { margin: 0; text-indent: 1.4em; }
    h1 + p, h2 + p, h3 + p, hr + p, blockquote + p, p:first-child { text-indent: 0; }
    h1 { font-size: 1.7em; font-weight: normal; text-align: center; margin: 3.5em 0 2.2em; letter-spacing: 0.02em; }
    h2 { font-size: 1.15em; font-weight: normal; font-variant: small-caps; letter-spacing: 0.06em; text-align: center; margin: 2.4em 0 1.2em; }
    h3 { font-size: 1em; font-style: italic; font-weight: normal; margin: 1.8em 0 0.6em; }
    blockquote { font-style: italic; margin: 1.2em 2em; }
    """)

    public static let moderne = ExportTheme(id: "moderne", name: String(localized: "Moderne"), summary: String(localized: "Sans sérif, aéré : notes, articles, documents de travail."), css: """
    body { font-family: -apple-system, "Avenir Next", "Helvetica Neue", Helvetica, Arial, sans-serif; font-size: 11pt; line-height: 1.55; }
    p { margin: 0 0 0.85em; }
    h1 { font-size: 2em; font-weight: 700; letter-spacing: -0.01em; margin: 1.6em 0 0.6em; line-height: 1.15; }
    h2 { font-size: 1.35em; font-weight: 650; margin: 1.8em 0 0.5em; }
    h3 { font-size: 1.05em; font-weight: 650; margin: 1.5em 0 0.4em; }
    blockquote { border-left: 3px solid #bbb; margin: 1em 0; padding: 0.1em 0 0.1em 1em; color: #444; }
    """)

    public static let manuscrit = ExportTheme(id: "manuscrit", name: String(localized: "Manuscrit"), summary: String(localized: "Courier, double interligne : le format des envois aux éditeurs."), css: """
    body { font-family: "Courier Prime", "Courier New", Courier, monospace; font-size: 12pt; line-height: 2; }
    p { margin: 0; text-indent: 2.5em; }
    h1 + p, h2 + p, h3 + p, hr + p, p:first-child { text-indent: 0; }
    h1 { font-size: 1em; font-weight: bold; text-align: center; text-transform: uppercase; margin: 6em 0 2em; }
    h2, h3 { font-size: 1em; font-weight: bold; margin: 2em 0 0; }
    blockquote { margin: 0 2.5em; }
    """)

    public static let all: [ExportTheme] = [.roman, .moderne, .manuscrit]

    public static func named(_ id: String) -> ExportTheme {
        all.first { $0.id == id } ?? .roman
    }

    static let commonCSS = """
    html { -webkit-text-size-adjust: 100%; }
    body { color: #1a1a1a; background: #fff; margin: 0; }
    img { max-width: 100%; height: auto; }
    a { color: inherit; }
    mark { background-color: #fff2a8; color: inherit; }
    hr { border: 0; text-align: center; margin: 1.6em 0; }
    hr::after { content: "*\\00a0\\00a0*\\00a0\\00a0*"; letter-spacing: 0.2em; }
    code, pre { font-family: "SF Mono", Menlo, Consolas, monospace; font-size: 0.88em; }
    pre { white-space: pre-wrap; text-align: left; background: #f5f5f3; padding: 0.8em 1em; border-radius: 4px; line-height: 1.4; }
    table { border-collapse: collapse; margin: 1em 0; text-align: left; }
    th, td { border-bottom: 1px solid #ccc; padding: 0.3em 0.8em 0.3em 0; }
    ul, ol { padding-left: 1.6em; }
    li p { text-indent: 0; }
    sup { line-height: 0; font-size: 0.75em; }
    .footnotes { font-size: 0.88em; margin-top: 3em; border-top: 1px solid #ccc; }
    .footnotes p { text-indent: 0; }
    section.chapter { break-before: page; page-break-before: always; }
    section.chapter:first-of-type { break-before: auto; page-break-before: auto; }
    .title-page { text-align: center; padding-top: 30vh; break-after: page; page-break-after: always; }
    .title-page h1 { margin: 0 0 0.6em; }
    .title-page .author { font-size: 1.15em; text-indent: 0; }
    h1, h2, h3 { break-after: avoid; page-break-after: avoid; }
    p { orphans: 2; widows: 2; }
    """

    static let screenCSS = """
    @media screen {
      body { max-width: 34em; margin: 0 auto; padding: 3.5em 1.5em 5em; }
      section.chapter + section.chapter { margin-top: 5em; }
    }
    """

    public var stylesheet: String { Self.commonCSS + "\n" + css }
}

public enum Exporter {
    /// Regroupe des feuilles en chapitres : une feuille « collée » se prolonge dans la suivante.
    public static func chapters(from sheets: [(sheet: Sheet, text: String)]) -> [ExportChapter] {
        var chapters: [ExportChapter] = []
        var previousGlued = false
        for (sheet, text) in sheets {
            let body = MarkdownRenderer.strippingComments(text).trimmingCharacters(in: .newlines)
            if previousGlued, !chapters.isEmpty {
                chapters[chapters.count - 1].markdown += "\n\n" + body
            } else {
                chapters.append(ExportChapter(title: sheet.title, markdown: body))
            }
            previousGlued = sheet.glued
        }
        return chapters
    }

    // Balises provisoires du surlignage : elles traversent le rendu Markdown, puis deviennent <mark>.
    private static let markOpen = "\u{E000}"
    private static let markClose = "\u{E001}"

    /// Markdown d'un chapitre → HTML, avec surlignage et typographie française.
    static func renderedBody(_ markdown: String, in document: ExportDocument, xhtml: Bool) -> String {
        var source = MarkdownRenderer.replacingHighlights(
            in: markdown,
            open: document.keepHighlights ? markOpen : "",
            close: document.keepHighlights ? markClose : ""
        )
        if document.frenchTypography { source = MarkdownRenderer.frenchSpacing(source) }
        let html = xhtml ? MarkdownRenderer.xhtml(from: source) : MarkdownRenderer.html(from: source)
        return html
            .replacingOccurrences(of: markOpen, with: "<mark>")
            .replacingOccurrences(of: markClose, with: "</mark>")
    }

    // MARK: HTML

    /// Page HTML autonome (sert aussi de source au PDF et à l'aperçu).
    public static func html(_ document: ExportDocument, theme: ExportTheme) -> String {
        var body = ""
        if document.includeTitlePage {
            body += "<header class=\"title-page\"><h1>\(escape(document.title))</h1>"
            if !document.author.isEmpty { body += "<p class=\"author\">\(escape(document.author))</p>" }
            body += "</header>\n"
        }
        for chapter in document.chapters {
            body += "<section class=\"chapter\">\n"
            body += renderedBody(chapter.markdown, in: document, xhtml: false)
            body += "</section>\n"
        }
        return """
        <!DOCTYPE html>
        <html lang="\(escape(document.language))">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(document.title))</title>
        \(document.author.isEmpty ? "" : "<meta name=\"author\" content=\"\(escape(document.author))\">")
        <style>
        \(theme.stylesheet)
        \(ExportTheme.screenCSS)
        </style>
        </head>
        <body>
        \(body)</body>
        </html>

        """
    }

    // MARK: Aperçu Quick Look

    /// Page d'aperçu d'un fichier Markdown dans le Finder (barre d'espace) : le texte tel qu'il se lit,
    /// en clair ou en sombre selon le Mac. Les commentaires (`%%`, `++…++`) et l'en-tête YAML n'y figurent pas.
    public static func quickLookPage(markdown: String, title: String) -> String {
        let source = MarkdownRenderer.strippingComments(MarkdownRenderer.strippingFrontmatter(markdown))
        let document = ExportDocument(title: title, chapters: [], frenchTypography: false, keepHighlights: true)
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="color-scheme" content="light dark">
        <title>\(escape(title))</title>
        <style>
        \(quickLookCSS)
        </style>
        </head>
        <body>
        <main>
        \(renderedBody(source, in: document, xhtml: false))</main>
        </body>
        </html>

        """
    }

    static let quickLookCSS = """
    :root { --fg: #1c1c1e; --muted: #6e6e73; --line: #d9d9de; --soft: #f3f3f5; --accent: #e52b2b; --bg: #ffffff; }
    @media (prefers-color-scheme: dark) {
      :root { --fg: #ececee; --muted: #9a9aa0; --line: #38383c; --soft: #1f1f21; --accent: #ff5a55; --bg: #141414; }
    }
    html { -webkit-text-size-adjust: 100%; }
    body { margin: 0; background: var(--bg); color: var(--fg); font: 16px/1.6 -apple-system, system-ui, "Helvetica Neue", sans-serif; -webkit-font-smoothing: antialiased; }
    main { max-width: 38em; margin: 0 auto; padding: 3.5em 2em 5em; }
    h1, h2, h3, h4 { line-height: 1.25; margin: 1.6em 0 0.5em; font-weight: 650; }
    h1 { font-size: 1.75em; margin-top: 0; }
    h2 { font-size: 1.35em; }
    h3 { font-size: 1.12em; }
    p { margin: 0 0 0.9em; }
    a { color: var(--accent); }
    mark { background: color-mix(in srgb, #ffd400 38%, transparent); color: inherit; border-radius: 2px; }
    blockquote { margin: 1em 0; padding: 0 0 0 1em; border-left: 2px solid var(--line); color: var(--muted); font-style: italic; }
    hr { border: 0; text-align: center; margin: 2em 0; color: var(--muted); }
    hr::after { content: "*\\00a0\\00a0*\\00a0\\00a0*"; letter-spacing: 0.2em; }
    code, pre { font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: 0.85em; }
    code { background: var(--soft); padding: 0.1em 0.3em; border-radius: 4px; }
    pre { background: var(--soft); padding: 0.9em 1.1em; border-radius: 6px; overflow-x: auto; line-height: 1.45; }
    pre code { background: none; padding: 0; }
    table { border-collapse: collapse; margin: 1em 0; }
    th, td { border-bottom: 1px solid var(--line); padding: 0.35em 0.9em 0.35em 0; text-align: left; }
    ul, ol { padding-left: 1.5em; }
    li::marker { color: var(--accent); }
    img { max-width: 100%; height: auto; }
    input[type=checkbox] { accent-color: var(--accent); margin: 0 0.45em 0 0; }
    li:has(> input[type=checkbox]) { list-style: none; margin-left: -1.2em; }
    .footnotes { font-size: 0.88em; margin-top: 3em; border-top: 1px solid var(--line); color: var(--muted); }
    """

    // MARK: Markdown

    /// Markdown standard : le surlignage devient `==texte==` (ou disparaît).
    public static func markdown(_ document: ExportDocument) -> String {
        let marker = document.keepHighlights ? "==" : ""
        let chapters = document.chapters.map {
            MarkdownRenderer.replacingHighlights(in: $0.markdown, open: marker, close: marker)
        }
        return chapters.joined(separator: "\n\n") + "\n"
    }

    // MARK: ePub 3

    public static func writeEPUB(_ document: ExportDocument, theme: ExportTheme, to destination: URL, now: Date = Date()) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("feuillet-epub-\(UUID().uuidString)", isDirectory: true)
        let meta = work.appendingPathComponent("META-INF", isDirectory: true)
        let oebps = work.appendingPathComponent("OEBPS", isDirectory: true)
        try fm.createDirectory(at: meta, withIntermediateDirectories: true)
        try fm.createDirectory(at: oebps, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        func write(_ string: String, _ url: URL) throws { try Data(string.utf8).write(to: url) }

        try write("application/epub+zip", work.appendingPathComponent("mimetype"))
        try write("""
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>

        """, meta.appendingPathComponent("container.xml"))
        try write(theme.stylesheet, oebps.appendingPathComponent("style.css"))

        let lang = escape(document.language)
        func page(title: String, body: String, extraAttributes: String = "") -> String {
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE html>
            <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(lang)" lang="\(lang)">
            <head>
            <meta charset="utf-8"/>
            <title>\(escape(title))</title>
            <link rel="stylesheet" type="text/css" href="style.css"/>
            </head>
            <body\(extraAttributes)>
            \(body)
            </body>
            </html>

            """
        }

        var manifest: [String] = []
        var spine: [String] = []
        var navItems: [String] = []

        if document.includeTitlePage {
            var body = "<header class=\"title-page\"><h1>\(escape(document.title))</h1>"
            if !document.author.isEmpty { body += "<p class=\"author\">\(escape(document.author))</p>" }
            body += "</header>"
            try write(page(title: document.title, body: body), oebps.appendingPathComponent("title.xhtml"))
            manifest.append("<item id=\"title\" href=\"title.xhtml\" media-type=\"application/xhtml+xml\"/>")
            spine.append("<itemref idref=\"title\"/>")
        }

        for (index, chapter) in document.chapters.enumerated() {
            let id = String(format: "chap-%03d", index + 1)
            // Pas de HTML brut dans l'ePub : il doit rester du XHTML bien formé.
            let html = renderedBody(chapter.markdown, in: document, xhtml: true)
            try write(page(title: chapter.title, body: "<section class=\"chapter\">\n\(html)</section>"), oebps.appendingPathComponent("\(id).xhtml"))
            manifest.append("<item id=\"\(id)\" href=\"\(id).xhtml\" media-type=\"application/xhtml+xml\"/>")
            spine.append("<itemref idref=\"\(id)\"/>")
            navItems.append("<li><a href=\"\(id).xhtml\">\(escape(chapter.title))</a></li>")
        }

        let contentsTitle = String(localized: "Sommaire")
        let nav = """
        <nav epub:type="toc" id="toc">
        <h1>\(contentsTitle)</h1>
        <ol>
        \(navItems.joined(separator: "\n"))
        </ol>
        </nav>
        """
        try write(page(title: contentsTitle, body: nav), oebps.appendingPathComponent("nav.xhtml"))

        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime]
        try write("""
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id" xml:lang="\(lang)">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="book-id">urn:uuid:\(UUID().uuidString.lowercased())</dc:identifier>
            <dc:title>\(escape(document.title))</dc:title>
            <dc:language>\(lang)</dc:language>
            \(document.author.isEmpty ? "" : "<dc:creator>\(escape(document.author))</dc:creator>")
            <meta property="dcterms:modified">\(stamp.string(from: now))</meta>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="css" href="style.css" media-type="text/css"/>
            \(manifest.joined(separator: "\n    "))
          </manifest>
          <spine>
            \(spine.joined(separator: "\n    "))
          </spine>
        </package>

        """, oebps.appendingPathComponent("content.opf"))

        // Le fichier mimetype doit être le premier de l'archive, et non compressé.
        try? fm.removeItem(at: destination)
        try zip(["-X0q", destination.path, "mimetype"], in: work)
        try zip(["-Xr9Dq", destination.path, "META-INF", "OEBPS"], in: work)
    }

    private static func zip(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw LibraryError.zipFailed(process.terminationStatus) }
    }

    static func escape(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
