#if canImport(WebKit) && canImport(UIKit)
import UIKit
import WebKit

/// Native host candidate. A04 integration must supply a fresh configuration,
/// local bundle validation, generation-bound delegate and scoped handlers.
/// Not instantiated by the legacy NYCGameScreen.
@MainActor final class NYCWebSessionHost: NYCSessionHost {
    private(set) var webView: WKWebView?
    private let inputSink: @MainActor (Bool)->Void
    init(configuration: WKWebViewConfiguration, container: UIView,
         inputSink: @escaping @MainActor (Bool)->Void) {
        let view=WKWebView(frame:container.bounds,configuration:configuration)
        view.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        view.isOpaque=true;view.backgroundColor = .black
        view.scrollView.backgroundColor = .black
        view.scrollView.isScrollEnabled=false
        view.scrollView.pinchGestureRecognizer?.isEnabled=false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.bounces=false
        view.isUserInteractionEnabled=false
        container.addSubview(view)
        self.webView=view;self.inputSink=inputSink
        inputSink(false)
    }
    func setInput(_ enabled:Bool){
        webView?.isUserInteractionEnabled=enabled
        inputSink(enabled)
        // JS adapter still needs to gate gamepad/keyboard (A05).
        webView?.evaluateJavaScript("window.__NYC_V7_INPUT__?.(\(enabled ? "true" : "false"))",completionHandler:nil)
    }
    func releaseInputs(){
        inputSink(false)
        webView?.evaluateJavaScript("window.__NYC_V7_RELEASE__?.()",completionHandler:nil)
    }
    func stopGPU(){
        webView?.evaluateJavaScript("window.__NYC_V7_BOOT_CANCELLED__=true;(window.__NYC_V7_STOP__ || window.__NYC_RUNTIME_STOP__)?.()",completionHandler:nil)
    }
    func detach(){
        guard let retired=webView else{return}
        webView=nil
        retired.isUserInteractionEnabled=false
        retired.navigationDelegate=nil;retired.uiDelegate=nil
        retired.configuration.userContentController.removeAllScriptMessageHandlers()
        retired.configuration.userContentController.removeAllUserScripts()
        retired.stopLoading()
        retired.removeFromSuperview()
        // Do not await JS or claim WebKit's underlying GPU process was killed.
    }
}
#endif
