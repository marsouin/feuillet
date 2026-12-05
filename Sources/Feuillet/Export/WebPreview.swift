import SwiftUI
import WebKit

/// Donne accès à la vue web de l'aperçu (le PDF est imprimé à partir d'elle).
final class WebViewHolder {
    weak var webView: WKWebView?
}

@MainActor
struct WebPreview: NSViewRepresentable {
    let html: String
    let holder: WebViewHolder

    final class Coordinator {
        var loadedHTML: String?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Le texte exporté peut contenir du HTML : on n'exécute aucun script.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        holder.webView = webView
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html
        webView.loadHTMLString(html, baseURL: nil)
    }
}
