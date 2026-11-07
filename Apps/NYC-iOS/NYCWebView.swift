import SwiftUI
import WebKit

/// Self-contained city renderer. Networking is not provided by this wrapper.
struct NYCWebView: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.add(context.coordinator, name: "veillinkGame")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = true
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false

        guard let city = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "City") else {
            webView.loadHTMLString("<h2 style='color:white;background:black'>City bundle missing. Run the offline build.</h2>", baseURL: nil)
            return webView
        }
        webView.loadFileURL(city, allowingReadAccessTo: city.deletingLastPathComponent())
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) { }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "veillinkGame", message.frameInfo.isMainFrame else { return }
            // Authentication, peer identity and packet transmission must be implemented
            // by a reviewed native adapter. Never trust JS-supplied identities.
            guard let packet = message.body as? [String: Any],
                  let kind = packet["type"] as? String,
                  kind.hasPrefix("nyc."),
                  let protocolVersion = packet["protocol"] as? Int,
                  protocolVersion == 1 else { return }
            // Deliberately no communication or encryption claim in Phase 0.
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // The game should not navigate to external websites without explicit UI review.
            let url = navigationAction.request.url
            decisionHandler((url?.isFileURL == true || url?.scheme == "about") ? .allow : .cancel)
        }
    }
}
