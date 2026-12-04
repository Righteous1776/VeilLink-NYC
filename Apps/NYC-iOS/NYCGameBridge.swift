import SwiftUI
import WebKit
import UIKit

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
    @Published private(set) var startupStage = "webview-loading"
    @Published private(set) var startupError: String?
    /// A generation change recreates any held SwiftUI buttons after a mode
    /// switch, map launch or app background transition.
    @Published private(set) var inputResetID = 0

    private let blackBox = NYCBlackBox()
    private var lastStartupProgress = ProcessInfo.processInfo.systemUptime
    private var navigationGeneration = 0
    private var runtimeHealth = NYCRuntimeHealth()
    private var runtimeMonitoring = false
    private var runtimeCheckpointFrame = -1
    @Published private(set) var runtimeFailed = false

    func recordPlatform(_ fields: [String: Any]) { blackBox.snapshot("platform-profile", fields) }
    private weak var webView: WKWebView?
    private var cityURL: URL?
    private var forcedWebGL2 = false
    private var directRender = false
    private var startupRecoveryReason: String?
    private var reachedReady = false
    private enum StartupBackend { case unknown, webGPU, webGL2 }
    private var startupBackend: StartupBackend = .unknown
    private var stageHistory: [String] = []
    private var startupStartedAt = ProcessInfo.processInfo.systemUptime
    private var startupPausedAt: TimeInterval?
    private var startupInactiveSeconds: TimeInterval = 0
    var diagnosticTrace: String { stageHistory.joined(separator: " → ") }

    func exportBlackBox() throws -> URL { try blackBox.export() }

    #if DEBUG
    func runBlackBoxSelfTest() {
        blackBox.record("native", "self-test-trigger")
        reportFailure("NYC_BLACKBOX_SELF_TEST")
        do {
            let url = try exportBlackBox()
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("NYC-BlackBox-self-test.jsonl")
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: url, to: destination)
        } catch {
            blackBox.snapshot("self-test-export-error", ["detail": error.localizedDescription])
        }
    }
    #endif

    func recordLifecycle(_ event: String) {
        blackBox.snapshot(event, ["stage": startupStage])
        let now = ProcessInfo.processInfo.systemUptime
        if event == "will-resign-active" {
            runtimeHealth.setActive(false, now: now)
            if !reachedReady, startupPausedAt == nil { startupPausedAt = now }
        }
        if event == "did-become-active" {
            runtimeHealth.setActive(true, now: now)
            if let pausedAt = startupPausedAt {
                startupInactiveSeconds += max(0, now - pausedAt)
                lastStartupProgress = now
                startupPausedAt = nil
            }
        }
        publishRuntimeState(active: event == "did-become-active" ? true : event == "will-resign-active" ? false : nil)
    }

    func publishRuntimeState(active: Bool? = nil) {
        let process = ProcessInfo.processInfo
        let fields: [String: Any] = [
            "thermal": process.thermalState.rawValue,
            "lowPower": process.isLowPowerModeEnabled,
            "active": active ?? (UIApplication.shared.applicationState == .active)
        ]
        blackBox.record("native", "runtime-state", fields)
        guard let data = try? JSONSerialization.data(withJSONObject: fields),
              let json = String(data: data, encoding: .utf8) else { return }
        webView?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nyc-native-runtime-state',{detail:\(json)}));", completionHandler: nil)
    }

    private func recordStage(_ stage: String) {
        blackBox.snapshot("stage", ["stage": stage, "generation": navigationGeneration, "backend": String(describing: startupBackend)])
        let elapsed = Int(max(0, ProcessInfo.processInfo.systemUptime - startupStartedAt) * 1000)
        stageHistory.append("\(elapsed)ms:\(stage)")
        if stageHistory.count > 48 { stageHistory.removeFirst(stageHistory.count - 48) }
    }

    func recordMemoryWarning() {
        recordStage("native-memory-warning")
        webView?.evaluateJavaScript("window.dispatchEvent(new Event('nyc-native-memory-warning'));", completionHandler: nil)
    }
    private var lastAnalog: [String: Double] = [:]
    private let holdActions: Set<String> = ["forward", "backward", "up", "down", "boost"]

    func attach(_ webView: WKWebView) {
        blackBox.snapshot("webview-attached", ["width": webView.bounds.width, "height": webView.bounds.height])
        navigationGeneration += 1
        self.webView = webView
        cityURL = nil
        forcedWebGL2 = false
        directRender = false
        startupRecoveryReason = nil
        reachedReady = false
        self.ready = false
        runtimeMonitoring = false
        runtimeFailed = false
        self.mapOpen = false
        startupStage = "webview-loading"
        startupError = nil
        lastAnalog.removeAll()
        inputResetID += 1
    }

    func loadCity(at url: URL) {
        cityURL = url
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? -1
        blackBox.snapshot("offline-bundle", ["bytes": size, "generation": navigationGeneration, "forceWebGL2": forcedWebGL2, "directRender": directRender])
        if let manifest = try? String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("manifest.json"), encoding: .utf8) {
            blackBox.record("native", "bundle-manifest", ["manifest": String(manifest.prefix(8192))])
        }
        webView?.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func navigationStarted() {
        navigationGeneration += 1
        ready = false
        reachedReady = false
        runtimeMonitoring = false
        runtimeFailed = false
        mapOpen = false
        startupStage = "html-navigation"
        startupBackend = forcedWebGL2 ? .webGL2 : .unknown
        startupStartedAt = ProcessInfo.processInfo.systemUptime
        lastStartupProgress = startupStartedAt
        startupInactiveSeconds = 0
        startupPausedAt = UIApplication.shared.applicationState == .active ? nil : startupStartedAt
        if startupRecoveryReason == nil { stageHistory.removeAll() }
        recordStage("html-navigation")
        startupError = nil
        lastAnalog.removeAll()
        inputResetID += 1
        startNavigationWatchdog()
        scheduleStartupSample(generation: navigationGeneration)
    }

    private func scheduleStartupSample(generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, generation == self.navigationGeneration,
                  !self.reachedReady, self.startupError == nil else { return }
            self.blackBox.snapshot("startup-heartbeat", ["stage": self.startupStage, "generation": generation])
            self.scheduleStartupSample(generation: generation)
        }
    }

    func navigationFinished() {
        blackBox.snapshot("navigation-finished", ["stage": startupStage])
        publishRuntimeState()
        if startupStage == "html-navigation" { startupStage = "html-loaded" }
    }

    private func startNavigationWatchdog() {
        let generation = navigationGeneration
        // This native watchdog continues to work if shader compilation or
        // the WebKit JavaScript thread stalls before sending another stage.
        // A15 cold starts compile the visible r187 TSL pipelines on demand.
        // Allow time for that first frame even when the JS thread is busy.
        let timeout: TimeInterval = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 75 : 60
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self = self, self.navigationGeneration == generation,
                  !self.reachedReady, self.startupError == nil else { return }
            // A suspended application cannot advance its WebKit startup.
            guard UIApplication.shared.applicationState == .active else {
                self.startNavigationWatchdog()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.lastStartupProgress < timeout && now - self.startupStartedAt - self.startupInactiveSeconds < 300 {
                self.startNavigationWatchdog()
                return
            }
            self.blackBox.snapshot("watchdog-timeout", ["idleSeconds": now - self.lastStartupProgress, "totalSeconds": now - self.startupStartedAt, "stage": self.startupStage])
            if self.isWebGPUStartupStage,
               self.recoverStartupWithWebGL2("等待首帧超时（\(self.startupStage)）") { return }
            self.reportFailure("启动超时，未收到首帧。最后阶段：" + self.startupStage)
        }
    }

    func receive(_ message: [String: Any]) {
        guard let version = message["protocol"] as? Int, version == 1,
              let type = message["type"] as? String else { return }
        switch type {
        case "nyc.diagnostic":
            guard let event = message["event"] as? String, event.count <= 80,
                  let detail = message["detail"] as? String else { return }
            if event == "pmrem-completed-unit" || event == "startup-compile-completed" || event == "gpu-postpass-end" || event == "gpu-program-end" { lastStartupProgress = ProcessInfo.processInfo.systemUptime }
            blackBox.record("web", event, ["detail": String(detail.prefix(8192)), "generation": navigationGeneration, "stage": startupStage])
        case "nyc.stage":
            if startupError == nil,
               let stage = message["stage"] as? String, !stage.isEmpty, stage.count <= 96 {
                startupStage = stage
                lastStartupProgress = ProcessInfo.processInfo.systemUptime
                recordStage(stage)
                switch stage {
                case "ios26-webgpu-adapter-probe", "ios26-webgpu-adapter-available", "renderer-creating-webgpu", "renderer-initializing-webgpu", "ios26-webgpu-ready":
                    startupBackend = .webGPU
                case "ios26-webgpu-no-adapter-webgl2", "ios26-webgpu-probe-error-webgl2", "renderer-creating-webgl2", "renderer-initializing-webgl2", "renderer-ready-webgl2":
                    startupBackend = .webGL2
                default: break
                }
                // Original HTML HUD does not install the optional native input host.
                // scene-ready is emitted only after the renderer's first-frame gate.
                if stage == "scene-ready" { ready = true; reachedReady = true; startRuntimeSupervisor() }
            }
        case "nyc.failure":
            if let stage = message["stage"] as? String, stage.count <= 96 { startupStage = stage }
            let detail = message["detail"] as? String ?? "Unknown rendering failure"
            blackBox.snapshot("js-failure", ["stage": startupStage, "detail": String(detail.prefix(8192))])
            if isWebGPUStartupStage, recoverStartupWithWebGL2("\(startupStage) · \(detail.prefix(140))") { return }
            reportFailure(detail)
        case "nyc.ready":
            guard startupError == nil else { return }
            lastAnalog.removeAll()
            startupError = nil
            startupStage = "scene-ready"
            ready = true
            reachedReady = true
            startRuntimeSupervisor()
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
        default: break
        }
    }

    private struct RuntimeEnvelope: Decodable {
        let frames: Int
        let maintenanceUnits: Int
        let phase: String
        let completionKind: String
        let contextLost: Bool
        let quality: String
        let checkpoint: NYCPlayerCheckpoint?
        var sample: NYCRuntimeHealth.Sample {
            .init(frames: frames, maintenanceUnits: maintenanceUnits, phase: phase, completionKind: completionKind, contextLost: contextLost, quality: quality)
        }
    }

    private func startRuntimeSupervisor() {
        guard !runtimeMonitoring, startupError == nil else { return }
        runtimeMonitoring = true
        runtimeCheckpointFrame = -1
        runtimeHealth.start(now: ProcessInfo.processInfo.systemUptime, active: UIApplication.shared.applicationState == .active)
        blackBox.snapshot("runtime-supervisor-start", ["generation": navigationGeneration])
        scheduleRuntimeTick(generation: navigationGeneration)
    }

    private func scheduleRuntimeTick(generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self, self.navigationGeneration == generation,
                  self.runtimeMonitoring, self.ready, self.startupError == nil else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let action = self.runtimeHealth.tick(now: now)
            self.handleRuntimeAction(action, generation: generation)
            if self.runtimeMonitoring { self.scheduleRuntimeTick(generation: generation) }
        }
    }

    private func handleRuntimeAction(_ action: NYCRuntimeHealth.Action, generation: Int) {
        switch action {
        case .idle: break
        case .failure(let reason):
            blackBox.snapshot("runtime-watchdog-failure", ["reason": reason, "generation": generation])
            reportFailure("运行监护检测到异常：" + reason)
        case .ping(let token):
            guard let webView = webView else {
                reportFailure("游戏 WebView 不可用")
                return
            }
            webView.evaluateJavaScript("JSON.stringify(window.__NYC_RUNTIME_HEALTH__?.())") { [weak self] result, error in
                guard let self = self, self.navigationGeneration == generation,
                      self.runtimeMonitoring, self.runtimeHealth.accepts(token: token) else { return }
                let value = (result as? String).flatMap { text -> RuntimeEnvelope? in
                    guard text.utf8.count <= 16384 else { return nil }
                    return try? JSONDecoder().decode(RuntimeEnvelope.self, from: Data(text.utf8))
                }
                let next = self.runtimeHealth.receive(token: token, now: ProcessInfo.processInfo.systemUptime, sample: value?.sample)
                if let value = value, next == .idle {
                    self.blackBox.snapshot("runtime-heartbeat", ["generation": generation, "frames": value.frames, "maintenanceUnits": value.maintenanceUnits,
                        "phase": value.phase, "completionKind": value.completionKind, "quality": value.quality])
                    if value.frames > self.runtimeCheckpointFrame, let checkpoint = value.checkpoint {
                        do {
                            if try NYCCheckpointStore.standard.save(checkpoint) {
                                self.runtimeCheckpointFrame = value.frames
                                self.blackBox.record("native", "runtime-checkpoint-saved", ["frames": value.frames])
                            }
                        } catch {
                            self.blackBox.record("native", "runtime-checkpoint-error", ["detail": error.localizedDescription])
                        }
                    }
                }
                if let error = error { self.blackBox.record("native", "runtime-heartbeat-error", ["detail": error.localizedDescription]) }
                self.handleRuntimeAction(next, generation: generation)
            }
        }
    }

    /// Restart the same rendering path; no automatic quality downgrade or restart loop.
    func restartCurrentRenderer() {
        guard let cityURL = cityURL else { return }
        navigationGeneration += 1
        runtimeMonitoring = false
        ready = false
        startupError = nil
        startupStage = "runtime-restarting"
        lastAnalog.removeAll()
        inputResetID += 1
        blackBox.snapshot("runtime-restart-requested", ["backend": String(describing: startupBackend), "direct": directRender])
        loadCity(at: cityURL)
    }

    /// Visible on-screen diagnostics even if the JS canvas or WebKit GPU process disappears.
    func reportFailure(_ message: String) {
        guard startupError == nil else { return }
        runtimeFailed = reachedReady
        runtimeMonitoring = false
        blackBox.snapshot(reachedReady ? "runtime-failure" : "startup-failure", ["stage": startupStage, "detail": String(message.prefix(8192))])
        if reachedReady {
            releaseAll()
            webView?.evaluateJavaScript("window.__NYC_RUNTIME_STOP__?.()", completionHandler: nil)
        }
        ready = false
        let priorFailure = startupRecoveryReason.map { "首次失败：\($0)。当前：" } ?? ""
        startupError = String((priorFailure + message).prefix(400))
        lastAnalog.removeAll()
        inputResetID += 1
    }

    func webContentProcessTerminated() {
        recordStage("webkit-content-process-terminated")
        if startupBackend != .webGL2, recoverStartupWithWebGL2("WebKit 页面内容进程退出（\(startupStage)）") { return }
        reportFailure("WebKit 页面内容进程已退出。终止原因需查看 iOS 诊断日志。")
    }

    private var isWebGPUStartupStage: Bool {
        // Backend identity survives generic stages such as city-building,
        // pipeline-building and first-frame-pending.
        return startupBackend == .webGPU
    }

    private func recoverStartupWithWebGL2(_ reason: String) -> Bool {
        guard !reachedReady, !forcedWebGL2, ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26,
              let webView = webView, let cityURL = cityURL else { return false }
        recordStage("recover-webgl2: " + String(reason.prefix(140)))
        startupRecoveryReason = reason
        reloadCity(cityURL, in: webView, direct: false)
        return true
    }

    func retryInCompatibilityMode() {
        guard let webView = webView, let cityURL = cityURL else { return }
        reloadCity(cityURL, in: webView, direct: true)
    }

    private func reloadCity(_ url: URL, in webView: WKWebView, direct: Bool) {
        navigationGeneration += 1
        runtimeMonitoring = false
        ready = false
        startupError = nil
        startupStage = "retrying-webgl2"
        blackBox.snapshot("retry", ["direct": direct, "generation": navigationGeneration])
        lastAnalog.removeAll()
        inputResetID += 1
        let scripts = webView.configuration.userContentController
        // A terminated page cannot persist retry flags. Install them in the
        // next document from native code and load the bundled file again.
        if !forcedWebGL2 {
            forcedWebGL2 = true
            scripts.addUserScript(WKUserScript(source: "window.__NYC_RETRY_WEBGL2__ = true;",
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if direct && !directRender {
            directRender = true
            scripts.addUserScript(WKUserScript(source: "window.__NYC_SAFE_WEBGL__ = true;",
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        loadCity(at: url)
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
