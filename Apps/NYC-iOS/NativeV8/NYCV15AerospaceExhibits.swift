import SwiftUI
import UIKit
import SceneKit
import GameController
import Combine

/// The original asset catalogue is a passive, fictional visitor exhibit.
/// No collectibles, rewards, operational instructions or launch sequences.
enum V15AerospaceExhibit: String, CaseIterable, Identifiable {
    case hangar = "aircraft-hangar"
    case bridge = "jet-bridge"
    case asteroid = "cratered-stony-asteroid"
    case airlock = "scifi-airlock"
    case cabin = "scifi-bridge-room"
    case spaceHangar = "scifi-hangar"

    var id: String { rawValue }
    var isSpace: Bool {
        self != .hangar && self != .bridge
    }
    var symbol: String {
        switch self {
        case .hangar, .spaceHangar: return "building.2"
        case .bridge: return "rectangle.connected.to.line.below"
        case .asteroid: return "moon.stars"
        case .airlock: return "door.left.hand.closed"
        case .cabin: return "rectangle.inset.filled"
        }
    }
    func title(_ chinese: Bool) -> String {
        switch self {
        case .hangar: return chinese ? "民航机库" : "Aviation hangar"
        case .bridge: return chinese ? "登机廊桥" : "Passenger bridge"
        case .asteroid: return chinese ? "岩石小行星" : "Stony asteroid"
        case .airlock: return chinese ? "科幻气闸舱" : "Fictional airlock"
        case .cabin: return chinese ? "科幻舰桥" : "Fictional observation room"
        case .spaceHangar: return chinese ? "科幻航天机库" : "Fictional hangar"
        }
    }
    func description(_ chinese: Bool) -> String {
        switch self {
        case .hangar: return chinese ? "观察原始建筑外观、屋顶与门体细节。" : "Inspect the authored exterior, roof and doors."
        case .bridge: return chinese ? "观察廊桥外观与材质细节。" : "Inspect the authored exterior and materials."
        case .asteroid: return chinese ? "观察岩石表面的陨石坑与纹理。" : "Inspect the authored craters and surface textures."
        case .airlock: return chinese ? "观察原创科幻舱段的视觉设计。" : "Inspect the fictional compartment's visual design."
        case .cabin: return chinese ? "观察科幻观景舱的内饰模型。" : "Inspect the fictional observation room."
        case .spaceHangar: return chinese ? "观察原创科幻场景的建筑结构。" : "Inspect the fictional architectural model."
        }
    }
}

enum V15ExhibitCamera: String, CaseIterable, Identifiable {
    case orbit, front, detail
    var id: String { rawValue }
    func title(_ chinese: Bool) -> String {
        switch self {
        case .orbit: return chinese ? "环绕" : "Orbit"
        case .front: return chinese ? "正面" : "Front"
        case .detail: return chinese ? "近景" : "Detail"
        }
    }
}

/// One original model is resident per exhibit. This is a display scene,
/// not a collision-certified or traversable interior.
@MainActor final class V15AerospaceExhibitScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let content = SCNNode()
    private let floor = SCNNode()
    private var current: V15AerospaceExhibit?
    private(set) var ready = false
    private(set) var notice = ""
    private var yaw = 0.65
    private var pitch = 0.36
    private var distance = 19.0
    private var targetY = 3.5

    init() {
        scene.rootNode.addChildNode(content)
        scene.rootNode.addChildNode(floor)
        scene.background.contents = UIColor(red: 0.075, green: 0.09, blue: 0.12, alpha: 1)
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.1
        camera.camera?.zFar = 120
        camera.camera?.fieldOfView = 48
        scene.rootNode.addChildNode(camera)
        addLight(.ambient, intensity: 700, color: UIColor(white: 0.84, alpha: 1), angle: SCNVector3Zero)
        addLight(.directional, intensity: 1050,
                 color: UIColor(red: 0.96, green: 0.92, blue: 0.83, alpha: 1),
                 angle: SCNVector3(-0.7, -0.8, 0))
        addLight(.directional, intensity: 500,
                 color: UIColor(red: 0.65, green: 0.80, blue: 1, alpha: 1),
                 angle: SCNVector3(-0.3, 2.2, 0))
        updateCamera()
    }

    private func addLight(_ type: SCNLight.LightType, intensity: CGFloat, color: UIColor,
                          angle: SCNVector3) {
        let node = SCNNode()
        let light = SCNLight()
        light.type = type
        light.intensity = intensity
        light.color = color
        node.light = light
        node.eulerAngles = angle
        scene.rootNode.addChildNode(node)
    }

    func install(_ exhibit: V15AerospaceExhibit) {
        guard current != exhibit else { return }
        current = exhibit
        ready = false
        notice = "Original asset unavailable"
        content.childNodes.forEach { $0.removeFromParentNode() }
        floor.childNodes.forEach { $0.removeFromParentNode() }
        targetY = 2.8
        if exhibit != .asteroid {
            let geometry = SCNBox(width: 18, height: 0.1, length: 18, chamferRadius: 0.04)
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = UIColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1)
            material.roughness.contents = 0.82
            geometry.materials = [material]
            let platform = SCNNode(geometry: geometry)
            platform.position.y = -0.06
            floor.addChildNode(platform)
        }
        scene.background.contents = exhibit.isSpace
            ? UIColor(red: 0.025, green: 0.035, blue: 0.06, alpha: 1)
            : UIColor(red: 0.075, green: 0.09, blue: 0.12, alpha: 1)
        guard let root = V15RailImportedModel.bundledAerospaceExhibitRoot() else {
            notice = "Exhibit pack not bundled"
            preset(.orbit)
            return
        }
        do {
            let original = try V15RailImportedModel(root: root, id: exhibit.rawValue,
                                                   profile: .aerospaceExhibits)
            let node = try original.instantiateAerospacePreview(span: 11)
            content.addChildNode(node)
            let bounds = node.boundingBox
            let center = Double(bounds.min.y + bounds.max.y) / 2
            if center.isFinite { targetY = max(0.2, min(5.5, center)) }
            ready = true
            notice = "Original LOD0 / source mip 0"
        } catch {
            notice = "Original rejected: " + String(describing: error)
        }
        preset(.orbit)
    }

    func preset(_ mode: V15ExhibitCamera) {
        switch mode {
        case .orbit: yaw = 0.65; pitch = 0.36; distance = 20
        case .front: yaw = 0; pitch = 0.08; distance = 21
        case .detail: yaw = 0.42; pitch = 0.24; distance = 13
        }
        updateCamera()
    }

    func rotate(horizontal: Double, vertical: Double) {
        guard horizontal.isFinite, vertical.isFinite else { return }
        yaw = (yaw + max(-0.3, min(0.3, horizontal))).truncatingRemainder(dividingBy: 2 * .pi)
        pitch = max(-0.12, min(1.1, pitch + max(-0.2, min(0.2, vertical))))
        updateCamera()
    }

    func zoom(_ amount: Double) {
        guard amount.isFinite else { return }
        distance = max(13, min(36, distance + max(-2, min(2, amount))))
        updateCamera()
    }

    private func updateCamera() {
        let horizontal = cos(pitch) * distance
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        camera.position = SCNVector3(Float(sin(yaw) * horizontal),
                                    Float(targetY + sin(pitch) * distance),
                                    Float(cos(yaw) * horizontal))
        camera.look(at: SCNVector3(0, Float(targetY), 0))
        SCNTransaction.commit()
    }
}

struct V15AerospaceExhibitView: UIViewRepresentable {
    let renderer: V15AerospaceExhibitScene
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = renderer.scene
        view.pointOfView = renderer.camera
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 30
        view.isPlaying = true
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {}
    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}

@MainActor final class V15AerospaceExhibitModel: ObservableObject {
    @Published private(set) var exhibit = V15AerospaceExhibit.hangar
    @Published private(set) var ready = false
    @Published private(set) var notice = ""
    @Published private(set) var mode = V15ExhibitCamera.orbit
    let renderer = V15AerospaceExhibitScene()
    private var active = false
    private var armed = false
    private var controllerID: ObjectIdentifier?
    private var previous = Set<Int>()
    private var lastTime: Double?
    private var lastDrag = CGSize.zero

    func open() {
        renderer.install(exhibit)
        ready = renderer.ready
        notice = renderer.notice
    }

    func setActive(_ value: Bool) {
        active = value
        armed = false
        previous.removeAll()
        lastTime = nil
        lastDrag = .zero
    }

    func select(_ next: V15AerospaceExhibit) {
        guard next != exhibit else { return }
        exhibit = next
        mode = .orbit
        open()
        armed = false
        previous.removeAll()
    }

    func camera(_ next: V15ExhibitCamera) {
        mode = next
        renderer.preset(next)
    }

    func drag(_ translation: CGSize) {
        let dx = Double(translation.width - lastDrag.width)
        let dy = Double(translation.height - lastDrag.height)
        lastDrag = translation
        renderer.rotate(horizontal: -dx * 0.008, vertical: dy * 0.006)
        armed = false
        previous.removeAll()
    }

    func endDrag() { lastDrag = .zero }
    func zoom(_ amount: Double) { renderer.zoom(amount) }

    private func step(_ delta: Int) {
        let entries = V15AerospaceExhibit.allCases
        guard let i = entries.firstIndex(of: exhibit) else { return }
        select(entries[(i + delta + entries.count) % entries.count])
    }

    /// Only model inspection is driven here. No gameplay command is emitted.
    func poll(_ now: Double) -> Bool {
        guard active, now.isFinite else { return false }
        let dt = lastTime.map { max(0, min(0.05, now - $0)) } ?? 0
        lastTime = now
        let controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        guard let controller = controllers.first(where: { ObjectIdentifier($0) == controllerID }) ?? controllers.first,
              let pad = controller.extendedGamepad else {
            controllerID = nil
            armed = false
            previous.removeAll()
            return false
        }
        let identity = ObjectIdentifier(controller)
        if controllerID != identity {
            controllerID = identity
            armed = false
            previous.removeAll()
        }
        let keys = Set([pad.buttonB.isPressed, pad.leftShoulder.isPressed,
                        pad.rightShoulder.isPressed, pad.buttonY.isPressed].enumerated()
            .filter { $0.element }.map { $0.offset })
        let x = Double(pad.rightThumbstick.xAxis.value)
        let y = Double(pad.rightThumbstick.yAxis.value)
        let zoom = Double(pad.rightTrigger.value - pad.leftTrigger.value)
        let analogNeutral = abs(x) <= 0.12 && abs(y) <= 0.12 &&
            pad.leftTrigger.value <= 0.05 && pad.rightTrigger.value <= 0.05
        guard armed else {
            if keys.isEmpty && analogNeutral { armed = true }
            return false
        }
        let edges = keys.subtracting(previous)
        previous = keys
        if keys.count == 1 && edges.count == 1 {
            if edges.contains(0) { setActive(false); return true }
            if edges.contains(1) { step(-1) }
            else if edges.contains(2) { step(1) }
            else if edges.contains(3) {
                let modes = V15ExhibitCamera.allCases
                let index = modes.firstIndex(of: mode) ?? 0
                camera(modes[(index + 1) % modes.count])
            }
        }
        if keys.isEmpty {
            if abs(x) > 0.12 || abs(y) > 0.12 {
                renderer.rotate(horizontal: x * dt * 1.6, vertical: y * dt * 1.1)
            }
            if abs(zoom) > 0.05 { renderer.zoom(zoom * dt * 8) }
        }
        return false
    }
}

struct V15AerospaceExhibitPanel: View {
    let chinese: Bool
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = V15AerospaceExhibitModel()
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            V15AerospaceExhibitView(renderer: model.renderer)
                .ignoresSafeArea()
                .gesture(DragGesture().onChanged { model.drag($0.translation) }
                    .onEnded { _ in model.endDrag() })
            VStack(spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("NYC / AEROSPACE EXHIBITS", "NYC / 航空航天展览"))
                            .font(.caption.bold()).foregroundColor(.cyan)
                        Text(model.exhibit.title(chinese)).font(.headline)
                        Text(model.ready ? tr("Original source model", "原始模型") : tr("Asset unavailable", "资源不可用"))
                            .font(.caption2)
                            .foregroundColor(model.ready ? .cyan : .orange)
                    }
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.buttonStyle(.bordered)
                }
                HStack(spacing: 4) {
                    ForEach(V15AerospaceExhibit.allCases) { item in
                        Button { model.select(item) } label: {
                            VStack(spacing: 3) {
                                Image(systemName: item.symbol)
                                Text(item.title(chinese)).font(.caption2).lineLimit(1)
                            }.frame(maxWidth: .infinity, minHeight: 34)
                        }.buttonStyle(.bordered)
                            .tint(model.exhibit == item ? .cyan : .white)
                    }
                }
                if !model.ready {
                    Text(model.notice).font(.caption2).padding(6)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                }
                Spacer(minLength: 0)
                HStack {
                    ForEach(V15ExhibitCamera.allCases) { camera in
                        Button(camera.title(chinese)) { model.camera(camera) }
                            .buttonStyle(.bordered).tint(model.mode == camera ? .cyan : .white)
                    }
                    Spacer()
                    Button { model.zoom(2) } label: { Image(systemName: "minus.magnifyingglass") }
                        .buttonStyle(.bordered)
                    Button { model.zoom(-2) } label: { Image(systemName: "plus.magnifyingglass") }
                        .buttonStyle(.bordered)
                }
                Text(model.exhibit.description(chinese)).font(.caption2)
                Text(tr("Drag / right stick: inspect · LB/RB: exhibit · Y: view · B: return",
                        "拖动 / 右摇杆：观察 · LB/RB：换展品 · Y：视角 · B：返回"))
                    .font(.caption2).foregroundColor(.secondary)
            }
            .padding(10)
            .foregroundColor(.white)
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("nyc.v15.aerospace.exhibits")
        .onAppear { model.open(); model.setActive(phase == .active) }
        .onDisappear { model.setActive(false) }
        .onChange(of: phase) { model.setActive($0 == .active) }
        .onReceive(timer) { _ in
            if model.poll(ProcessInfo.processInfo.systemUptime) { close() }
        }
    }
}
