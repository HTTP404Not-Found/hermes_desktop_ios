import SwiftUI
import WebKit

/// A WKWebView that refuses to open anything on its own — the desktop's guest
/// content rule (GHSA-9f4c-93c8-jc8g) applies to the phone too.
struct WebPreviewView: UIViewRepresentable {
    var url: URL? = nil
    /// Content to render in place of a URL — a delivered HTML file, or an SVG
    /// the image decoder cannot open.
    var html: String? = nil
    var onLoadFailure: (String) -> Void

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if let html {
            guard context.coordinator.loadedHTML != html else { return }
            context.coordinator.loadedHTML = html
            webView.loadHTMLString(html, baseURL: nil)
            return
        }
        guard let url, webView.url != url else { return }
        webView.load(URLRequest(url: url))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onLoadFailure: onLoadFailure)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLoadFailure: (String) -> Void
        var loadedHTML: String?

        init(onLoadFailure: @escaping (String) -> Void) {
            self.onLoadFailure = onLoadFailure
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation?,
            withError error: Error
        ) {
            onLoadFailure(error.localizedDescription)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation?,
            withError error: Error
        ) {
            onLoadFailure(error.localizedDescription)
        }

        /// Guest content never drives the system browser by itself.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            // The blank page a string of HTML is loaded into; nothing else
            // off the web may navigate.
            if scheme == "about", url.absoluteString == "about:blank" {
                decisionHandler(.allow)
            } else if scheme == "http" || scheme == "https" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
