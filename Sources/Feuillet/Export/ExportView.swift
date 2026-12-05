import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FeuilletCore

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, epub, html, docx, rtf, markdown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pdf: return "PDF"
        case .epub: return "ePub"
        case .html: return String(localized: "Page web (HTML)")
        case .docx: return "Word (.docx)"
        case .rtf: return String(localized: "Texte enrichi (.rtf)")
        case .markdown: return "Markdown"
        }
    }

    var fileExtension: String {
        switch self {
        case .pdf: return "pdf"
        case .epub: return "epub"
        case .html: return "html"
        case .docx: return "docx"
        case .rtf: return "rtf"
        case .markdown: return "md"
        }
    }

    /// Les formats dont la mise en page vient du thème.
    var usesTheme: Bool { self != .markdown }
}

@MainActor
struct ExportView: View {
    let request: ExportRequest

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @AppStorage("exportFormat") private var formatID = ExportFormat.pdf.rawValue
    @AppStorage("exportTheme") private var themeID = ExportTheme.roman.id
    @AppStorage("exportPaper") private var paperID = PaperFormat.a4.id
    @AppStorage("exportFrenchTypography") private var frenchTypography = AppLanguage.isFrench
    @AppStorage("exportTitlePage") private var titlePage = false
    @AppStorage("exportHighlights") private var keepHighlights = true
    @AppStorage(Prefs.author) private var author = ""

    @State private var title: String
    @State private var chapters: [ExportChapter] = []
    @State private var holder = WebViewHolder()
    @State private var isExporting = false
    @State private var failure: String?

    init(request: ExportRequest) {
        self.request = request
        _title = State(initialValue: request.title)
    }

    private var format: ExportFormat { ExportFormat(rawValue: formatID) ?? .pdf }
    private var theme: ExportTheme { ExportTheme.named(themeID) }
    private var paper: PaperFormat { PaperFormat.named(paperID) }

    private var document: ExportDocument {
        ExportDocument(
            title: title,
            author: author,
            language: AppLanguage.isFrench ? "fr" : "en",
            chapters: chapters,
            includeTitlePage: titlePage,
            frenchTypography: frenchTypography,
            keepHighlights: keepHighlights
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            options
                .frame(width: 300)

            Divider()

            WebPreview(html: Exporter.html(document, theme: theme), holder: holder)
                .frame(minWidth: 480)
        }
        .frame(minWidth: 860, idealWidth: 980, minHeight: 560, idealHeight: 680)
        .onAppear {
            chapters = model.exportChapters(for: request)
        }
        .alert("Export impossible", isPresented: failureBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section("Document") {
                    TextField("Titre", text: $title)
                    TextField("Auteur", text: $author)
                    LabeledContent("Contenu") {
                        Text(summary)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Format") {
                    Picker("Format", selection: $formatID) {
                        ForEach(ExportFormat.allCases) { format in
                            Text(format.label).tag(format.rawValue)
                        }
                    }
                    if format == .pdf {
                        Picker("Papier", selection: $paperID) {
                            ForEach(PaperFormat.all) { paper in
                                Text(paper.name).tag(paper.id)
                            }
                        }
                    }
                    Toggle("Conserver le surlignage", isOn: $keepHighlights)
                }

                if format.usesTheme {
                    Section("Mise en page") {
                        Picker("Thème", selection: $themeID) {
                            ForEach(ExportTheme.all) { theme in
                                Text(theme.name).tag(theme.id)
                            }
                        }
                        Text(theme.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Toggle("Page de titre", isOn: $titlePage)
                        Toggle("Espaces insécables à la française", isOn: $frenchTypography)
                    }
                }
            }
            .formStyle(.grouped)

            Spacer(minLength: 0)
            Divider()

            HStack {
                if isExporting {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Exporter…") { export() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isExporting || chapters.isEmpty)
            }
            .padding(14)
        }
    }

    private var summary: String {
        let sheets = request.sheets.count
        let words = request.sheets.reduce(0) { $0 + $1.stats.words }
        let chapterText = Fmt.isSingular(Double(chapters.count)) ? String(localized: "\(chapters.count) chapitre") : String(localized: "\(chapters.count) chapitres")
        let sheetText = Fmt.isSingular(Double(sheets)) ? String(localized: "\(sheets) feuille") : String(localized: "\(sheets) feuilles")
        return "\(sheetText) · \(chapterText) · \(Fmt.words(words))"
    }

    private var failureBinding: Binding<Bool> {
        Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } }
        )
    }

    // MARK: Export

    @MainActor
    private func export() {
        let format = self.format
        let panel = NSSavePanel()
        panel.nameFieldStringValue = SheetText.fileStem(for: title) + "." + format.fileExtension
        if let type = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isExporting = true
        Task { @MainActor in
            do {
                try await write(format, to: url)
                isExporting = false
                NSWorkspace.shared.activateFileViewerSelecting([url])
                dismiss()
            } catch {
                isExporting = false
                failure = error.localizedDescription
            }
        }
    }

    @MainActor
    private func write(_ format: ExportFormat, to url: URL) async throws {
        let document = self.document
        let html = Exporter.html(document, theme: theme)

        switch format {
        case .pdf:
            guard let webView = holder.webView else { throw ExportError.previewNotReady }
            try await PDFRenderer().render(webView, to: url, paper: paper)
        case .epub:
            try Exporter.writeEPUB(document, theme: theme, to: url)
        case .html:
            try Data(html.utf8).write(to: url, options: .atomic)
        case .markdown:
            try Data(Exporter.markdown(document).utf8).write(to: url, options: .atomic)
        case .docx, .rtf:
            guard let attributed = NSAttributedString(
                html: Data(html.utf8),
                options: [.characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
            ) else { throw ExportError.conversionFailed }
            let type: NSAttributedString.DocumentType = format == .docx ? .officeOpenXML : .rtf
            let data = try attributed.data(
                from: NSRange(location: 0, length: attributed.length),
                documentAttributes: [.documentType: type]
            )
            try data.write(to: url, options: .atomic)
        }
    }
}
