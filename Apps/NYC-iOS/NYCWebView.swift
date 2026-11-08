import SwiftUI
import WebKit

/// Self-contained city renderer. Networking is not provided by this wrapper.
struct NYCWebView: UIViewRepresentable {
    @ObservedObject var bridge: NYCGameBridge

    func makeCoordinator() -> Coordinator { Coordinator(bridge: bridge) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.add(context.coordinator, name: "veillinkGame")
        // iOS 15/16 have no production WebGPU in WKWebView. Inject before
        // the bundled city script; Three.js will select its WebGL2 backend.
        // This does not remove scene geometry, node materials or city data.
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let forceWebGL = major < 17 ? "true" : "false"
        let bootstrap = "window.__NYC_FORCE_WEBGL2__ = \(forceWebGL); window.__NYC_IOS_MAJOR__ = \(major); window.__NYC_NATIVE_GAME_UI__ = true;"
        configuration.userContentController.addUserScript(WKUserScript(
            source: bootstrap,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        bridge.attach(webView)
        webView.navigationDelegate = context.coordinator
        // Keep an explicit dark surface even before WKWebView paints its HTML.
        // UIKit / WebKit otherwise flash white on some iOS 15 appearances.
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false

        guard let city = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "City") else {
            bridge.reportFailure("IPA 中找不到 City/index.html，游戏资源未能正确打包。")
            return webView
        }
        webView.loadFileURL(city, allowingReadAccessTo: city.deletingLastPathComponent())
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) { }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let bridge: NYCGameBridge
        init(bridge: NYCGameBridge) { self.bridge = bridge }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "veillinkGame", message.frameInfo.isMainFrame else { return }
            // Authentication, peer identity and packet transmission must be implemented
            // by a reviewed native adapter. Never trust JS-supplied identities.
            guard let packet = message.body as? [String: Any],
                  let kind = packet["type"] as? String,
                  kind.hasPrefix("nyc."),
                  let protocolVersion = packet["protocol"] as? Int,
                  protocolVersion == 1 else { return }
            // These are local HUD state messages only. No game networking is implied.
            if kind == "nyc.ready" || kind == "nyc.mode" || kind == "nyc.map" ||
                kind == "nyc.stage" || kind == "nyc.failure" {
                bridge.receive(packet)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            bridge.navigationStarted()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            bridge.navigationFinished()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            bridge.reportFailure("离线网页打开失败：\(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                     withError error: Error) {
            bridge.reportFailure("网页加载中断：\(error.localizedDescription)")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            bridge.reportFailure("iOS WebKit 渲染进程被系统终止，可能与图形内存有关。")
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // The game should not navigate to external websites without explicit UI review.
            let url = navigationAction.request.url
            decisionHandler((url?.isFileURL == true || url?.scheme == "about") ? .allow : .cancel)
        }
    }
}
