import AppKit
import WebKit

enum ExportError: LocalizedError {
    case previewNotReady
    case pdfFailed
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .previewNotReady: return String(localized: "L'aperçu n'est pas encore prêt. Réessaie dans un instant.")
        case .pdfFailed: return String(localized: "La création du PDF a échoué.")
        case .conversionFailed: return String(localized: "La conversion du document a échoué.")
        }
    }
}

struct PaperFormat: Identifiable, Hashable {
    let id: String
    let name: String
    /// En points (1/72 de pouce).
    let size: NSSize
    let margin: CGFloat

    static let a4 = PaperFormat(id: "A4", name: "A4", size: NSSize(width: 595.28, height: 841.89), margin: 71)
    static let a5 = PaperFormat(id: "A5", name: String(localized: "A5 (livre de poche)"), size: NSSize(width: 419.53, height: 595.28), margin: 48)
    static let letter = PaperFormat(id: "Letter", name: "US Letter", size: NSSize(width: 612, height: 792), margin: 72)
    static let all = [a4, a5, letter]

    static func named(_ id: String) -> PaperFormat {
        all.first { $0.id == id } ?? .a4
    }
}

/// PDF paginé : on passe par le système d'impression, à partir de la vue web de l'aperçu.
@MainActor
final class PDFRenderer: NSObject {
    private var continuation: CheckedContinuation<Void, Error>?

    func render(_ webView: WKWebView, to url: URL, paper: PaperFormat) async throws {
        guard let window = webView.window, !webView.isLoading else { throw ExportError.previewNotReady }

        let info = NSPrintInfo()
        info.paperSize = paper.size
        info.topMargin = paper.margin
        info.bottomMargin = paper.margin
        info.leftMargin = paper.margin
        info.rightMargin = paper.margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary().setObject(url as NSURL, forKey: NSPrintInfo.AttributeKey.jobSavingURL.rawValue as NSString)

        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        // Sans cadre explicite, l'opération d'impression d'une WKWebView produit des pages vides.
        operation.view?.frame = NSRect(origin: .zero, size: paper.size)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            operation.runModal(
                for: window,
                delegate: self,
                didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
                contextInfo: nil
            )
        }
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let pending = continuation
        continuation = nil
        if success {
            pending?.resume()
        } else {
            pending?.resume(throwing: ExportError.pdfFailed)
        }
    }
}
