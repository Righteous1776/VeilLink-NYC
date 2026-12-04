import SwiftUI
import UIKit

/// The complete original city HTML and its HUD render offline in WKWebView.
/// The optional native HUD remains available for comparison, but is not default.
struct NYCGameScreen: View {
    @StateObject private var bridge = NYCGameBridge()
    @State private var exportItem: NYCBlackBoxExport?
    @State private var exportError: String?

    private func exportDiagnostics() {
        do { exportItem = NYCBlackBoxExport(url: try bridge.exportBlackBox()) }
        catch { exportError = error.localizedDescription }
    }
    // Default to the original HTML HUD/UX. The existing native HUD is an explicit
    // developer opt-in only, never a silent replacement of the original UI.
    private let nativeHUDEnabled = UserDefaults.standard.bool(forKey: "NYCNativeHUDOptIn")

    var body: some View {
        ZStack {
            NYCWebView(bridge: bridge, nativeHUDEnabled: nativeHUDEnabled)
                .ignoresSafeArea()

            if nativeHUDEnabled {
                NYCNativeHUD(bridge: bridge)
            }

            if !bridge.ready && bridge.startupError == nil {
                VStack { HStack { Spacer(); Button("导出黑匣子", action: exportDiagnostics)
                    .font(.caption).padding(8).background(.ultraThinMaterial).cornerRadius(8) }; Spacer() }
                    .padding(12).zIndex(100)
            }

            // Only shown when the rendering engine or WKWebView actually
            // fails. The original city HUD stays untouched in healthy play.
            if let error = bridge.startupError {
                ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.yellow)
                    Text(bridge.runtimeFailed ? "游戏运行中断" : "城市画面未能显示")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.87))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("诊断阶段：" + bridge.startupStage)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.65))
                    if bridge.runtimeFailed {
                        Button("按当前画质恢复游戏") { bridge.restartCurrentRenderer() }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("使用兼容渲染重试") {
                        bridge.retryInCompatibilityMode()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.yellow)
                    .foregroundColor(.black)
                    Button("导出完整黑匣子 (.jsonl)", action: exportDiagnostics)
                        .buttonStyle(.borderedProminent)
                    Button("复制诊断信息") {
                        UIPasteboard.general.string = bridge.startupStage + " | " + error + "\n" + bridge.diagnosticTrace
                    }
                    .font(.caption)
                    .foregroundColor(.white)
                }
                .padding(16)
                }
                .frame(maxWidth: 420, maxHeight: 300)
                .background(RoundedRectangle(cornerRadius: 18)
                    .fill(Color.black.opacity(0.94)))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(Color.white.opacity(0.22), lineWidth: 1))
                .padding(16)
                .zIndex(200)
            }
        }
        .sheet(item: $exportItem) { item in NYCBlackBoxShare(url: item.url) }
        .alert("导出失败", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("确定", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            bridge.recordLifecycle("will-resign-active")
            bridge.releaseAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            bridge.recordMemoryWarning()
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            bridge.publishRuntimeState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            bridge.publishRuntimeState()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // UIKit can cancel gestures without delivering onEnded.
            bridge.recordLifecycle("did-become-active")
            bridge.releaseAll()
        }
    }
}

private struct NYCBlackBoxExport: Identifiable { let url: URL; var id: URL { url } }
private struct NYCBlackBoxShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct NYCNativeHUD: View {
    @ObservedObject var bridge: NYCGameBridge

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 375
            VStack(spacing: 0) {
                HStack {
                    // The real-time canvas map is already drawn within the
                    // city WebView at top-left; leave its hit area unobstructed.
                    Spacer(minLength: 150)
                    nativeTopMenu
                        .disabled(!bridge.ready)
                        .opacity(bridge.ready ? 1 : 0.48)
                }
                Spacer(minLength: 0)
                if !bridge.mapOpen {
                    HStack(alignment: .bottom, spacing: 8) {
                        SteeringPad(size: compact ? 100 : 118) { bridge.steer($0) }
                        Spacer(minLength: 8)
                        rightHandControls(compact: compact)
                    }
                    .id(bridge.inputResetID)
                    .disabled(!bridge.ready)
                    .opacity(bridge.ready ? 1 : 0.48)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .padding(.top, 7)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var nativeTopMenu: some View {
        HStack(spacing: 7) {
            GlassTap(symbol: bridge.mapOpen ? "xmark" : "map.fill", label: "地图") {
                bridge.toggleMap()
            }
            GlassTap(symbol: "camera.rotate", label: "镜头") {
                bridge.nextCamera()
            }
            Menu {
                Section("行动方式") {
                    ForEach(NYCTravelMode.allCases) { mode in
                        Button { bridge.select(mode) } label: {
                            Label(mode.title, systemImage: mode.symbol)
                        }
                    }
                }
                Section("时间与光照") {
                    Button("黄金时刻") { bridge.setTime("golden") }
                    Button("正午") { bridge.setTime("midday") }
                    Button("蓝调时刻") { bridge.setTime("twilight") }
                    Button("午夜") { bridge.setTime("midnight") }
                }
                Button("重置镜头") { bridge.resetCamera() }
            } label: {
                GlassSurface(symbol: "line.3.horizontal", label: bridge.mode.title, size: 46)
            }
        }
    }

    @ViewBuilder
    private func rightHandControls(compact: Bool) -> some View {
        let aux: CGFloat = compact ? 46 : 52
        let pedalWidth: CGFloat = compact ? 50 : 59
        let throttleHeight: CGFloat = compact ? 95 : 121
        let brakeHeight: CGFloat = compact ? 75 : 94
        HStack(alignment: .bottom, spacing: 7) {
            VStack(spacing: 7) {
                switch bridge.mode {
                case .car:
                    GlassTap(symbol: "speaker.wave.2.fill", label: "喇叭", size: aux) { bridge.horn() }
                    HoldGlassButton(symbol: "bolt.fill", label: "加速", color: .yellow,
                                    width: aux, height: aux) { bridge.hold("boost", pressed: $0) }
                case .person:
                    HoldGlassButton(symbol: "figure.run", label: "冲刺", color: .yellow,
                                    width: aux, height: aux) { bridge.hold("boost", pressed: $0) }
                    HoldGlassButton(symbol: "arrow.up", label: "跳跃", color: .white,
                                    width: aux, height: aux) { bridge.hold("up", pressed: $0) }
                case .cyclist:
                    HoldGlassButton(symbol: "bolt.fill", label: "冲刺", color: .yellow,
                                    width: aux, height: aux) { bridge.hold("boost", pressed: $0) }
                    GlassTap(symbol: "camera.rotate", label: "复位", size: aux) { bridge.resetCamera() }
                case .helicopter:
                    HoldGlassButton(symbol: "arrow.up", label: "上升", color: .white,
                                    width: aux, height: aux) { bridge.hold("up", pressed: $0) }
                    HoldGlassButton(symbol: "arrow.down", label: "下降", color: .white,
                                    width: aux, height: aux) { bridge.hold("down", pressed: $0) }
                    HoldGlassButton(symbol: "bolt.fill", label: "加速", color: .yellow,
                                    width: aux, height: aux) { bridge.hold("boost", pressed: $0) }
                }
            }
            HoldGlassButton(symbol: "arrow.down", label: "刹车", color: .white,
                            width: pedalWidth, height: brakeHeight) {
                bridge.hold("backward", pressed: $0)
            }
            HoldGlassButton(symbol: "arrow.up", label: bridge.mode == .person ? "前进" : "油门",
                            color: .yellow, width: pedalWidth, height: throttleHeight) {
                bridge.hold("forward", pressed: $0)
            }
        }
    }
}

private struct GlassSurface: View {
    let symbol: String
    let label: String
    var size: CGFloat = 48

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
            Text(label).font(.system(size: 9, weight: .medium)).lineLimit(1)
        }
        .foregroundColor(.white.opacity(0.92))
        .frame(width: size, height: size)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
            .stroke(Color.white.opacity(0.23), lineWidth: 0.8))
    }
}

private struct GlassTap: View {
    let symbol: String
    let label: String
    var size: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassSurface(symbol: symbol, label: label, size: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct HoldGlassButton: View {
    let symbol: String
    let label: String
    let color: Color
    let width: CGFloat
    let height: CGFloat
    let onHold: (Bool) -> Void
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 22, weight: .bold))
            Text(label).font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(pressed ? .black : color)
        .frame(width: width, height: height)
        .background(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(pressed ? Color.yellow.opacity(0.87) : Color.black.opacity(0.09))
        )
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
            .stroke(pressed ? Color.yellow.opacity(0.93) : Color.white.opacity(0.25), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 19))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                if !pressed { pressed = true; onHold(true) }
            }
            .onEnded { _ in
                if pressed { pressed = false; onHold(false) }
            })
        .onDisappear {
            if pressed { pressed = false; onHold(false) }
        }
        .accessibilityLabel(label)
    }
}

/// One left thumb controls *steering only*. Forward/reverse are exclusively
/// held on the right, leaving the rest of the 3D scene touchable for camera orbit.
private struct SteeringPad: View {
    let size: CGFloat
    let onSteer: (Double) -> Void
    @State private var steering = 0.0

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().stroke(Color.white.opacity(0.23), lineWidth: 1)
            HStack {
                Image(systemName: "chevron.left")
                Spacer()
                Image(systemName: "chevron.right")
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(.white.opacity(0.48))
            .padding(.horizontal, 10)
            Image(systemName: "steeringwheel")
                .font(.system(size: size * 0.46, weight: .ultraLight))
                .foregroundColor(.white.opacity(0.88))
                .rotationEffect(.degrees(steering * 58))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                let horizontal = Double((value.location.x - size * 0.5) / (size * 0.38))
                let next = max(-1, min(1, horizontal))
                if abs(next - steering) > 0.025 {
                    steering = next
                    onSteer(next)
                }
            }
            .onEnded { _ in
                steering = 0
                onSteer(0)
            })
        .onDisappear {
            steering = 0
            onSteer(0)
        }
        .accessibilityLabel("左手转向摇杆")
    }
}
