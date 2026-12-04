import SwiftUI
import WebKit

/// Self-contained city renderer. Networking is not provided by this wrapper.
struct NYCWebView: UIViewRepresentable {
    @ObservedObject var bridge: NYCGameBridge
    var nativeHUDEnabled = false

    func makeCoordinator() -> Coordinator { Coordinator(bridge: bridge) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.add(context.coordinator, name: "veillinkGame")
        configuration.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "nycEnvironment")
        configuration.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "nycCheckpoint")
        // Safari/WebKit 26 ships WebGPU. Prefer it on iOS 26, but the bundled
        // engine still probes an actual adapter before selecting its backend.
        // Older iOS versions retain the WebGL2 path. No scene assets or effects
        // are removed for the iPhone 13 Pro / A15 target.
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let forceWebGL = major < 26 ? "true" : "false"
        let nativeUIFlag = nativeHUDEnabled ? "true" : "false"
        var platform = NYCPlatformProfile.current()
        platform["environmentPack"] = NYCEnvironmentPack.available
        bridge.recordPlatform(platform)
        let platformData = try? JSONSerialization.data(withJSONObject: platform, options: [.sortedKeys])
        let platformJSON = platformData.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let bootstrap = "window.__NYC_PLATFORM__ = Object.freeze(\(platformJSON)); window.__NYC_FORCE_WEBGL2__ = \(forceWebGL); window.__NYC_IOS_MAJOR__ = \(major); window.__NYC_NATIVE_GAME_UI__ = \(nativeUIFlag);"
        configuration.userContentController.addUserScript(WKUserScript(
            source: bootstrap,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        let diagnostics = #"""
        (() => {
          let normalCount = 0, criticalCount = 0, windowStart = performance.now();
          const emit = (event, value) => {
            const now = performance.now();
            if (now - windowStart >= 10000) { normalCount = 0; criticalCount = 0; windowStart = now; }
            const critical = /failure|error|unhandledrejection|context-lost|device-lost/.test(event);
            // Reserve error delivery beyond normal quota, with a separate bounded burst.
            if (critical ? ++criticalCount > 60 : ++normalCount > 120) return;
            try {
              let detail = typeof value === 'string' ? value : JSON.stringify(value);
              window.webkit.messageHandlers.veillinkGame.postMessage({
                protocol: 1, type: 'nyc.diagnostic', event, detail: String(detail).slice(0,8192)
              });
            } catch (_) {}
          };
          window.__NYC_DIAGNOSTIC__ = emit;
          const format = x => {
            try {
              if (x instanceof Error) return x.name + ': ' + x.message + '\n' + (x.stack || '');
              return typeof x === 'string' ? x : JSON.stringify(x);
            } catch (_) { return String(x); }
          };
          for (const level of ['error','warn','info','log']) {
            const original = console[level].bind(console);
            console[level] = (...args) => {
              original(...args);
              emit('console-' + level, args.map(format).join(' ').slice(0,8192));
            };
          }
          window.addEventListener('error', e => emit('window-error', {
            message: e.message || 'resource error', line: e.lineno, column: e.colno,
            stack: e.error && e.error.stack
          }), true);
          window.addEventListener('unhandledrejection', e => emit('unhandled-rejection', format(e.reason)));
          const viewport = () => ({width:innerWidth,height:innerHeight,dpr:devicePixelRatio,
            visualWidth:window.visualViewport?.width,visualHeight:window.visualViewport?.height,
            webgpu:!!navigator.gpu,secureContext:window.isSecureContext,visibility:document.visibilityState});
          emit('document-start', viewport());
          document.addEventListener('DOMContentLoaded', () => emit('dom-content-loaded', viewport()));
          document.addEventListener('visibilitychange', () => emit('visibility', viewport()));
          window.addEventListener('pagehide', () => emit('pagehide', viewport()));
        })();
        """#
        configuration.userContentController.addUserScript(WKUserScript(
            source: diagnostics, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        bridge.attach(webView)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = true
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        // Three.js handles pinch/orbit; disable WKWebView page zoom.
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        // A paired Mac can inspect WebKit shader/GPU errors on debug builds.
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--nyc-blackbox-self-test") {
            DispatchQueue.main.async { bridge.runBlackBoxSelfTest() }
            return webView
        }
        #endif

        guard let city = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "City") else {
            bridge.reportFailure("IPA 内缺少 City/index.html；离线城市没有正确打包。")
            return webView
        }
        bridge.loadCity(at: city)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) { }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        let bridge: NYCGameBridge
        private var activeNavigation: WKNavigation?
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
               kind == "nyc.stage" || kind == "nyc.failure" || kind == "nyc.diagnostic" {
                bridge.receive(packet)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
            guard message.frameInfo.isMainFrame,
                  let city = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "City"),
                  message.frameInfo.request.url?.standardizedFileURL == city.standardizedFileURL,
                  let packet = message.body as? [String: Any]
            else { replyHandler(nil, "Invalid local resource request"); return }
            if message.name == "nycCheckpoint" {
                guard packet["kind"] as? String == "read" else { replyHandler(nil, "Invalid checkpoint request"); return }
                replyHandler(NYCCheckpointStore.standard.restoreJSON() ?? "", nil)
                return
            }
            guard message.name == "nycEnvironment",
                  let preset = packet["preset"] as? String,
                  let lod = packet["lod"] as? Int, let face = packet["face"] as? Int
            else { replyHandler(nil, "Invalid environment asset request"); return }
            do { replyHandler(try NYCEnvironmentPack.read(preset: preset, lod: lod, face: face), nil) }
            catch { replyHandler(nil, "Environment asset integrity/read failure: " + error.localizedDescription) }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            activeNavigation = navigation
            bridge.navigationStarted()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let navigation = navigation, navigation === activeNavigation else { return }
            bridge.navigationFinished()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            guard let navigation = navigation, navigation === activeNavigation else { return }
            bridge.reportFailure("离线城市导航失败：\((error as NSError).domain)/\((error as NSError).code) · \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                     withError error: Error) {
            guard let navigation = navigation, navigation === activeNavigation else { return }
            bridge.reportFailure("城市页面加载失败：\((error as NSError).domain)/\((error as NSError).code) · \(error.localizedDescription)")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            activeNavigation = nil
            bridge.webContentProcessTerminated()
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // The game should not navigate to external websites without explicit UI review.
            let url = navigationAction.request.url
            decisionHandler((url?.isFileURL == true || url?.scheme == "about") ? .allow : .cancel)
        }
    }
}
