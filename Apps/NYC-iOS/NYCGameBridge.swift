import SwiftUI
import WebKit

enum NYCTravelMode: String, CaseIterable, Identifiable {
    case person, car, cyclist, helicopter

    var id: String { rawValue }
    var title: String {
        switch self {
        case .person: return "步行"
        case .car: return "驾驶"
        case .cyclist: return "骑行"
        case .helicopter: return "直升机"
        }
    }
    var symbol: String {
        switch self {
        case .person: return "figure.walk"
        case .car: return "car.fill"
        case .cyclist: return "bicycle"
        case .helicopter: return "airplane"
        }
    }
}

/// The iOS native HUD only sends local game-control commands.
/// Encrypted VeilLink networking, identity and private keys never pass here.
@MainActor
final class NYCGameBridge: ObservableObject {
    @Published private(set) var ready = false
    @Published private(set) var mode: NYCTravelMode = .car
    @Published private(set) var mapOpen = false
    /// A generation change recreates any held SwiftUI buttons after a mode
    /// switch, map launch or app background transition.
    @Published private(set) var inputResetID = 0
    @Published private(set) var startupStage = "正在打开离线城市…"
    @Published private(set) var startupError: String? = nil
    private var navigationGeneration = 0

    var diagnosticSummary: String {
        "VeilLink NYC | iOS \(ProcessInfo.processInfo.operatingSystemVersionString) | stage: \(startupStage) | error: \(startupError ?? "none")"
    }

    private func setStartupStage(_ next: String) {
        guard !ready && startupError == nil else { return }
        startupStage = String(next.prefix(140))
    }

    func navigationStarted() {
        navigationGeneration += 1
        ready = false
        mapOpen = false
        lastAnalog.removeAll()
        inputResetID += 1
        startupError = nil
        startupStage = "正在读取 IPA 内置的离线 HTML…"
    }

    func navigationFinished() {
        setStartupStage("离线 HTML 已加载，等待 JavaScript 和图形初始化…")
        let generation = navigationGeneration
        // The original TSL world has a large shader compilation step.
        // A timeout reports a blocked startup without falsely declaring success.
        DispatchQueue.main.asyncAfter(deadline: .now() + 75) { [weak self] in
            guard let self = self, self.navigationGeneration == generation, !self.ready,
                  self.startupError == nil else { return }
            self.startupError = "城市未能在规定时间内完成首帧。请重载，并复制此处的诊断信息。"
        }
    }

    func reportFailure(_ detail: String) {
        guard !ready else { return }
        startupError = String(detail.prefix(480))
        inputResetID += 1
    }

    func reload() {
        guard let view = webView else {
            reportFailure("游戏 WebView 没有创建，请重新打开 App。")
            return
        }
        navigationStarted()
        view.reload()
    }

    private weak var webView: WKWebView?
    private var lastAnalog: [String: Double] = [:]
    private let holdActions: Set<String> = ["forward", "backward", "up", "down", "boost"]

    func attach(_ webView: WKWebView) {
        self.webView = webView
        self.ready = false
        self.mapOpen = false
        lastAnalog.removeAll()
        inputResetID += 1
        startupError = nil
        startupStage = "启动离线渲染引擎…"
    }

    func receive(_ message: [String: Any]) {
        guard let version = message["protocol"] as? Int, version == 1,
              let type = message["type"] as? String else { return }
        switch type {
        case "nyc.ready":
            lastAnalog.removeAll()
            startupError = nil
            startupStage = "纽约城市已成功渲染"
            ready = true
            if let name = message["mode"] as? String, let next = NYCTravelMode(rawValue: name) {
                mode = next
            }
        case "nyc.mode":
            if let name = message["mode"] as? String, let next = NYCTravelMode(rawValue: name) {
                mode = next
                lastAnalog.removeAll()
            }
        case "nyc.map":
            if let open = message["open"] as? Bool {
                mapOpen = open
                if open { releaseAll() }
            }
        case "nyc.stage":
            if let stage = message["detail"] as? String { setStartupStage(stage) }
        case "nyc.failure":
            let stage = message["stage"] as? String ?? "unknown"
            let detail = message["detail"] as? String ?? "未提供错误信息"
            reportFailure("阶段 \(String(stage.prefix(60)))：\(detail)")
        default: break
        }
    }

    private func command(_ kind: String, _ fields: [String: Any] = [:]) {
        guard ready, let webView = webView else { return }
        var object: [String: Any] = ["protocol": 1, "kind": kind]
        for (key, value) in fields { object[key] = value }
        guard JSONSerialization.isValidJSONObject(object),
              let bytes = try? JSONSerialization.data(withJSONObject: object),
              let json = String(data: bytes, encoding: .utf8) else { return }
        // JSON serialization prevents accidentally evaluating an interpolated
        // string as JavaScript code. The receiver still validates every field.
        webView.evaluateJavaScript("window.VeilLinkNYCGame && window.VeilLinkNYCGame.command(\(json));",
                                   completionHandler: nil)
    }

    func steer(_ value: Double) {
        guard ready, !mapOpen else { return }
        let normalized = max(-1, min(1, value))
        if abs(normalized - (lastAnalog["steer"] ?? 0)) < 0.035 && normalized != 0 { return }
        lastAnalog["steer"] = normalized
        command("steer", ["value": normalized])
    }

    func hold(_ action: String, pressed: Bool) {
        guard ready, !mapOpen, holdActions.contains(action) else { return }
        let value = pressed ? 1.0 : 0.0
        if lastAnalog[action] == value { return }
        lastAnalog[action] = value
        command("control", ["action": action, "value": value])
    }

    func releaseAll() {
        lastAnalog.removeAll()
        inputResetID += 1
        command("release")
    }

    func select(_ next: NYCTravelMode) {
        releaseAll()
        mode = next
        command("mode", ["mode": next.rawValue])
    }

    func toggleMap() {
        releaseAll()
        command("map", ["open": !mapOpen])
    }

    func nextCamera() { command("camera") }
    func resetCamera() { command("reset-camera") }
    func horn() { command("horn") }
    func setTime(_ preset: String) { command("time", ["preset": preset]) }
}
