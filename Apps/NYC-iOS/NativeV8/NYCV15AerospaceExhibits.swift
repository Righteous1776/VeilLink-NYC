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
    private let routeLayer = SCNNode()
    private var current: V15AerospaceExhibit?
    private(set) var ready = false
    private(set) var notice = ""
    private var orbit = V15ExhibitOrbit()

    init() {
        scene.rootNode.addChildNode(content)
        scene.rootNode.addChildNode(floor)
        scene.rootNode.addChildNode(routeLayer)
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
        orbit.center(2.8)
        routeLayer.childNodes.forEach { $0.removeFromParentNode() }
        buildConcourse()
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
            orbit.center(center)
            ready = true
            notice = "Original LOD0 / source mip 0"
        } catch {
            notice = "Original rejected: " + String(describing: error)
        }
        preset(.orbit)
    }

    private func buildConcourse() {
        let half = CGFloat(V15ExhibitConcourse.floorHalf)
        let display = CGFloat(V15ExhibitConcourse.displayHalf)
        let paving = SCNMaterial()
        paving.lightingModel = .physicallyBased
        paving.diffuse.contents = UIColor(red: 0.16, green: 0.18, blue: 0.21, alpha: 1)
        paving.roughness.contents = 0.82
        let trim = SCNMaterial()
        trim.lightingModel = .physicallyBased
        trim.diffuse.contents = UIColor(red: 0.32, green: 0.38, blue: 0.43, alpha: 1)
        let base = SCNBox(width: half*2, height: 0.12, length: half*2, chamferRadius: 0.02)
        base.materials = [paving]
        let platform = SCNNode(geometry: base)
        platform.position.y = -0.06
        floor.addChildNode(platform)
        func strip(x: Float, z: Float, width: CGFloat, length: CGFloat, y: Float) {
            let shape = SCNBox(width: width, height: 0.025, length: length, chamferRadius: 0)
            shape.materials = [trim]
            let node = SCNNode(geometry: shape)
            node.position = SCNVector3(x, y, z)
            floor.addChildNode(node)
        }
        for direction in [Float(-1), Float(1)] {
            strip(x: direction*Float(display), z: 0, width: 0.07, length: display*2, y: 0.015)
            strip(x: 0, z: direction*Float(display), width: display*2, length: 0.07, y: 0.015)
            strip(x: direction*Float(half-0.05), z: 0, width: 0.10, length: half*2, y: 0.015)
            strip(x: 0, z: direction*Float(half-0.05), width: half*2, length: 0.10, y: 0.015)
        }
        for stop in V15ExhibitStop.allCases {
            let shape = SCNCylinder(radius: 0.38, height: 0.018)
            shape.materials = [trim]
            let node = SCNNode(geometry: shape)
            node.position = SCNVector3(Float(stop.position.x), 0.012, Float(stop.position.z))
            floor.addChildNode(node)
        }
    }

    func walkView(_ frame: V15ExhibitWalkFrame) {
        let target = frame.target
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        camera.camera?.fieldOfView = 68
        camera.position = SCNVector3(Float(frame.position.x), Float(frame.eyeY), Float(frame.position.z))
        camera.look(at: SCNVector3(Float(target.x), Float(target.y), Float(target.z)))
        SCNTransaction.commit()
    }

    func showRoute(_ route: V15IndoorPath?) {
        routeLayer.childNodes.forEach { $0.removeFromParentNode() }
        guard let route else { return }
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 0.32, green: 0.83, blue: 0.90, alpha: 1)
        for (a,b) in zip(route.points,route.points.dropFirst()) {
            let length = a.distance(b)
            guard length > 0.01 else { continue }
            let geometry = SCNBox(width: 0.065, height: 0.018, length: CGFloat(length), chamferRadius: 0)
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.position = SCNVector3(Float((a.x+b.x)*0.5), 0.026, Float((a.z+b.z)*0.5))
            node.eulerAngles.y = Float(atan2(b.x-a.x,b.z-a.z))
            routeLayer.addChildNode(node)
        }
    }

    func preset(_ mode: V15ExhibitCamera) {
        camera.camera?.fieldOfView = 48
        showRoute(nil)
        if let preset = V15ExhibitOrbit.Preset(rawValue: mode.rawValue) {
            orbit.preset(preset)
        }
        updateCamera()
    }

    func rotate(horizontal: Double, vertical: Double) {
        orbit.rotate(horizontal: horizontal, vertical: vertical)
        updateCamera()
    }

    func zoom(_ amount: Double) {
        orbit.zoom(amount)
        updateCamera()
    }

    private func updateCamera() {
        let pose = orbit.pose
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        camera.position = SCNVector3(Float(pose.x), Float(pose.y), Float(pose.z))
        camera.look(at: SCNVector3(0, Float(pose.targetY), 0))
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
    @Published private(set) var walking = false
    @Published private(set) var destination = V15ExhibitStop.far
    @Published private(set) var walkFrame = V15ExhibitWalk().frame
    @Published private(set) var remaining: Double?
    private var walk = V15ExhibitWalk()
    private var guide = V15ExhibitWalkGuide()
    private var held = Set<WalkKey>()
    enum WalkKey: Hashable { case left, right, forward, back }
    let renderer = V15AerospaceExhibitScene()
    private var active = false
    private var armed = false
    private var controllerID: ObjectIdentifier?
    private var previous = Set<Int>()
    private var lastTime: Double?
    private var lastDrag = CGSize.zero
    private var dragging = false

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
        dragging = false
        held.removeAll()
        walk.setPaused(!value || !walking)
        walk.release()
    }

    func select(_ next: V15AerospaceExhibit) {
        guard next != exhibit else { return }
        exhibit = next
        mode = .orbit
        walking = false
        walk.reset()
        guide.clear()
        held.removeAll()
        remaining = nil
        open()
        armed = false
        previous.removeAll()
    }

    func camera(_ next: V15ExhibitCamera) {
        if walking { toggleWalking() }
        mode = next
        renderer.preset(next)
    }

    func toggleWalking() {
        guard ready else { return }
        walking.toggle()
        armed = false
        previous.removeAll()
        held.removeAll()
        walk.setPaused(!walking || !active)
        walk.release()
        if walking {
            updateWalk()
        } else {
            renderer.preset(mode)
            guide.clear()
            remaining = nil
        }
    }

    func selectDestination(_ stop: V15ExhibitStop) {
        destination = stop
        if walking { updateWalk() }
    }

    func hold(_ key: WalkKey, pressed: Bool) {
        guard walking && active else { return }
        let wasEmpty = held.isEmpty
        if pressed { held.insert(key) } else { held.remove(key) }
        if wasEmpty && !held.isEmpty {
            walk.release()
            walk.sample(.init(), eligible: true)
            armed = false
            previous.removeAll()
        }
        if held.isEmpty { walk.release() }
    }

    private func updateWalk() {
        walkFrame = walk.frame
        let old = guide.route
        guide.update(position: walkFrame.position, stop: destination)
        remaining = guide.progress?.remaining
        if guide.route != old { renderer.showRoute(guide.route) }
        renderer.walkView(walkFrame)
    }

    func drag(_ translation: CGSize) {
        if !dragging {
            dragging = true
            if held.isEmpty { walk.release() }
        }
        let dx = Double(translation.width - lastDrag.width)
        let dy = Double(translation.height - lastDrag.height)
        lastDrag = translation
        if walking {
            walk.rotate(horizontal: dx*0.008, vertical: -dy*0.006)
            updateWalk()
        } else { renderer.rotate(horizontal: -dx * 0.008, vertical: dy * 0.006) }
        armed = false
        previous.removeAll()
    }

    func endDrag() {
        lastDrag = .zero
        dragging = false
        armed = false
        previous.removeAll()
    }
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
        if walking && !held.isEmpty {
            let x = (held.contains(.right) ? 1.0 : 0) - (held.contains(.left) ? 1.0 : 0)
            let z = (held.contains(.forward) ? 1.0 : 0) - (held.contains(.back) ? 1.0 : 0)
            walk.sample(.init(strafe: x, forward: z), eligible: true)
            walk.advance(dt)
            updateWalk()
            return false
        }
        if dragging { return false }
        let controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        guard let controller = controllers.first(where: { ObjectIdentifier($0) == controllerID }) ?? controllers.first,
              let pad = controller.extendedGamepad else {
            controllerID = nil
            armed = false
            previous.removeAll()
            if walking { walk.release(); updateWalk() }
            return false
        }
        let identity = ObjectIdentifier(controller)
        if controllerID != identity {
            controllerID = identity
            armed = false
            previous.removeAll()
            walk.release()
        }
        let keys = Set([pad.buttonB.isPressed, pad.leftShoulder.isPressed,
                        pad.rightShoulder.isPressed, pad.buttonY.isPressed, pad.buttonX.isPressed, pad.buttonA.isPressed].enumerated()
            .filter { $0.element }.map { $0.offset })
        let x = Double(pad.rightThumbstick.xAxis.value)
        let y = Double(pad.rightThumbstick.yAxis.value)
        let zoom = Double(pad.rightTrigger.value - pad.leftTrigger.value)
        let lx = Double(pad.leftThumbstick.xAxis.value)
        let ly = Double(pad.leftThumbstick.yAxis.value)
        let analogNeutral = abs(lx) <= 0.12 && abs(ly) <= 0.12 && abs(x) <= 0.12 && abs(y) <= 0.12 &&
            pad.leftTrigger.value <= 0.05 && pad.rightTrigger.value <= 0.05
        guard armed else {
            if keys.isEmpty && analogNeutral {
                armed = true
                if walking { walk.sample(.init(), eligible: true) }
            }
            return false
        }
        let edges = keys.subtracting(previous)
        previous = keys
        if keys.count == 1 && edges.count == 1 {
            if edges.contains(0) { setActive(false); return true }
            if edges.contains(4) { toggleWalking(); return false }
            if walking && edges.contains(5) {
                let stops = V15ExhibitStop.allCases
                let index = stops.firstIndex(of: destination) ?? 0
                selectDestination(stops[(index+1)%stops.count])
                walk.release(); armed = false
                return false
            }
            if edges.contains(1) { step(-1) }
            else if edges.contains(2) { step(1) }
            else if edges.contains(3) {
                let modes = V15ExhibitCamera.allCases
                let index = modes.firstIndex(of: mode) ?? 0
                camera(modes[(index + 1) % modes.count])
            }
        }
        if walking {
            if keys.isEmpty {
                walk.sample(.init(strafe: lx, forward: ly, turn: x, look: y), eligible: true)
                walk.advance(dt)
            } else { walk.release(); armed = false }
            updateWalk()
            return false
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
                    Button { model.toggleWalking() } label: {
                        Label(model.walking ? tr("Inspect", "观察") : tr("Walk", "步行"), systemImage: model.walking ? "viewfinder" : "figure.walk")
                            .font(.caption.bold()).frame(minHeight: 40)
                    }.buttonStyle(.bordered).disabled(!model.ready)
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
                if model.walking {
                    HStack(spacing: 6) {
                        ForEach(V15ExhibitStop.allCases) { stop in
                            Button(stop.title(chinese)) { model.selectDestination(stop) }
                                .font(.caption2).buttonStyle(.bordered)
                                .tint(model.destination == stop ? .cyan : .white)
                        }
                        Spacer()
                        if let remaining = model.remaining {
                            Text(String(format: "~%.1f m", remaining)).font(.caption.monospacedDigit())
                        }
                    }
                    HStack {
                        walkButton("arrow.left", .left)
                        walkButton("arrow.up", .forward)
                        walkButton("arrow.down", .back)
                        walkButton("arrow.right", .right)
                        Spacer()
                        Text(tr("Visitor concourse", "公共参观步道")).font(.caption2)
                        Text(String(format: "%.1f m/s", model.walkFrame.speed)).font(.caption.monospacedDigit())
                    }
                } else {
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
                }
                Text(model.exhibit.description(chinese)).font(.caption2)
                Text(model.walking ? tr("LS walk · RS look · A destination · X inspect · B return", "左摇杆步行 · 右摇杆观察 · A 换目标 · X 观察 · B 返回") : tr("Drag / right stick: inspect · LB/RB: exhibit · X walk · B return", "拖动 / 右摇杆：观察 · LB/RB：换展品 · X 步行 · B 返回"))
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

    private func walkButton(_ icon: String, _ key: V15AerospaceExhibitModel.WalkKey) -> some View {
        Image(systemName: icon)
            .frame(width: 48, height: 42)
            .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in model.hold(key, pressed: true) }
                .onEnded { _ in model.hold(key, pressed: false) })
    }

}
