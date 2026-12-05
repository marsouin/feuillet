import Foundation
import QuickLookUI
import UniformTypeIdentifiers
import FeuilletCore

/// Aperçu des fichiers Markdown dans le Finder (barre d'espace) : le texte mis en page, plutôt que la source.
/// Le nom Objective-C est figé : l'Info.plist de l'extension le désigne (NSExtensionPrincipalClass).
@objc(PreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let markdown = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let page = Exporter.quickLookPage(markdown: markdown, title: url.deletingPathExtension().lastPathComponent)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 820, height: 1000)) { _ in
            Data(page.utf8)
        }
    }
}
