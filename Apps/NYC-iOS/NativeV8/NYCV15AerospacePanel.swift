import SwiftUI
import UIKit
import SceneKit
import GameController
import Combine

/// Isolated visual review only. The scene is a fictional scenic corridor,
/// not a reconstructed airport, real airspace, or flight training simulator.
final class V15AerospaceScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let scenery = SCNNode()
    private let vehicle = SCNNode()
    private var markers: [SCNNode] = []
    private var installedRide: V15AerospaceRide?
    private(set) var sourceReady = false
    private(set) var sourceStatus = "No model selected"

    init() {
        scene.rootNode.addChildNode(scenery)
        scene.rootNode.addChildNode(vehicle)
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 58
        camera.camera?.zNear = 0.1
        camera.camera?.zFar = 180
        camera.position = SCNVector3(12, 9, 16)
        camera.look(at: SCNVector3(0, 2, -3))
        scene.rootNode.addChildNode(camera)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 650
        ambient.light?.color = UIColor(red: 0.76, green: 0.82, blue: 1, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 1050
        key.eulerAngles = SCNVector3(-0.85, -0.65, 0)
        scene.rootNode.addChildNode(key)
    }

    func install(_ ride: V15AerospaceRide) {
        guard installedRide != ride else { return }
        installedRide = ride
        sourceReady = false
        vehicle.childNodes.forEach { $0.removeFromParentNode() }
        scenery.childNodes.forEach { $0.removeFromParentNode() }
        markers.removeAll(keepingCapacity: true)
        makeScenery(ride.domain)
        guard let root = V15RailImportedModel.bundledAerospaceRoot() else {
            sourceStatus = "Source pack not bundled"
            return
        }
        do {
            let model = try V15RailImportedModel(root: root, id: ride.rawValue, profile: .aerospace)
            vehicle.addChildNode(try model.instantiateAerospacePreview(span: 9))
            sourceReady = true
            sourceStatus = "Source LOD0 · offline"
        } catch {
            // Never silently replace a rejected original with a proxy model.
            sourceStatus = "Source model rejected: " + String(describing: error)
        }
    }

    private func material(_ color: UIColor, luminous: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = luminous ? .constant : .physicallyBased
        m.diffuse.contents = color
        if luminous { m.emission.contents = color }
        return m
    }

    private func makeScenery(_ domain: V15AerospaceDomain) {
        let isSpace = domain == .fictionalSpace
        scene.background.contents = isSpace
            ? UIColor(red: 0.025, green: 0.035, blue: 0.065, alpha: 1)
            : UIColor(red: 0.41, green: 0.58, blue: 0.76, alpha: 1)
        scene.fogStartDistance = isSpace ? 110 : 65
        scene.fogEndDistance = 170
        scene.fogColor = scene.background.contents ?? UIColor.black
        let surface = material(UIColor(red: 0.20, green: 0.24, blue: 0.29, alpha: 1))
        let line = material(UIColor(red: 0.46, green: 0.76, blue: 0.90, alpha: 1), luminous: true)
        if domain == .campus {
            let floor = SCNBox(width: 36, height: 0.3, length: 130, chamferRadius: 0)
            floor.materials = [surface]
            let node = SCNNode(geometry: floor)
            node.position = SCNVector3(0, -0.19, -24)
            scenery.addChildNode(node)
        }
        for i in 0..<V15AerospaceVisual.markerCount {
            let group = SCNNode()
            for side in [-1.0, 1.0] {
                let geometry = SCNBox(width: 0.16, height: 0.16, length: 1.6, chamferRadius: 0.03)
                geometry.materials = [line]
                let node = SCNNode(geometry: geometry)
                node.position = SCNVector3(Float(side * 11), domain == .campus ? 0.02 : -3, 0)
                group.addChildNode(node)
            }
            group.position.z = Float(i * -6)
            scenery.addChildNode(group)
            markers.append(group)
        }
        if isSpace {
            let white = material(UIColor(white: 0.9, alpha: 1), luminous: true)
            let star = SCNSphere(radius: 0.045)
            star.segmentCount = 5
            star.materials = [white]
            let stars = SCNNode()
            for i in 0..<96 {
                // Deterministic decorative sky, no external astronomy data.
                let n = SCNNode(geometry: star)
                n.position = SCNVector3(Float((i * 37) % 90 - 45),
                                        Float((i * 19) % 42 + 8),
                                        Float(-25 - (i * 29) % 105))
                stars.addChildNode(n)
            }
            scenery.addChildNode(stars.flattenedClone())
        }
    }

    func update(_ frame: V15AerospaceFrame) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        for (i, marker) in markers.enumerated() {
            if let z = V15AerospaceVisual.markerPosition(index: i, distance: frame.distance,
                                                          domain: frame.ride.domain) {
                marker.position.z = Float(z)
            }
        }
        vehicle.position = SCNVector3(Float(frame.lane * 4), frame.ride.domain == .campus ? 0 : 2, 0)
        SCNTransaction.commit()
    }
}

struct V15AerospaceSceneView: UIViewRepresentable {
    let renderer: V15AerospaceScene
    let frame: V15AerospaceFrame
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = renderer.scene
        view.pointOfView = renderer.camera
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 30
        view.isPlaying = true
        renderer.update(frame)
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {
        renderer.update(frame)
        view.isPlaying = !frame.paused
    }
    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}

@MainActor final class V15AerospacePanelModel: ObservableObject {
    @Published private(set) var frame: V15AerospaceFrame
    @Published private(set) var connected = false
    @Published private(set) var sourceReady = false
    @Published private(set) var sourceStatus = ""
    @Published private(set) var exhibitRequested = false
    let renderer = V15AerospaceScene()
    private var motion = V15AerospaceMotion()
    private var active = false
    private var userPaused = false
    private var lastTime: Double?
    private var controllerID: ObjectIdentifier?
    private var touch = V15AerospaceTouchState()
    private var touchOwned: Bool { touch.active }
    private var menuArmed = false
    private var oldKeys = Set<Int>()
    private var exitRequested = false

    init() { frame = motion.frame }

    func open() {
        renderer.install(frame.ride)
        sourceReady = renderer.sourceReady
        sourceStatus = renderer.sourceStatus
    }

    func setActive(_ value: Bool) {
        active = value
        resetInput()
        motion.setPaused(!active || userPaused || !sourceReady)
        publish()
    }

    func togglePause() {
        userPaused.toggle()
        resetInput()
        motion.setPaused(!active || userPaused || !sourceReady)
        publish()
    }

    func select(_ ride: V15AerospaceRide) {
        guard ride != frame.ride else { return }
        resetInput()
        motion.select(ride)
        renderer.install(ride)
        sourceReady = renderer.sourceReady
        sourceStatus = renderer.sourceStatus
        motion.setPaused(!active || userPaused || !sourceReady)
        publish()
    }

    func requestExhibits() {
        setActive(false)
        exhibitRequested = true
    }

    func returnFromExhibits(active: Bool) {
        exhibitRequested = false
        setActive(active)
    }

    private func resetInput() {
        lastTime = nil
        touch.reset()
        motion.release()
        menuArmed = false
        oldKeys.removeAll()
    }

    func touchKey(_ key: V15AerospaceTouchKey, held: Bool) {
        guard active, !userPaused, sourceReady else { return }
        if held && !touchOwned {
            motion.release()
            motion.sample(.init(), eligible: true)
            menuArmed = false
            oldKeys.removeAll()
        }
        touch.set(key, held: held)
        if touchOwned {
            motion.sample(touch.input, eligible: true)
        } else {
            motion.release()
        }
    }

    func tick(_ now: Double) -> Bool {
        guard active, now.isFinite else { return false }
        let elapsed = lastTime.map { now - $0 } ?? 0
        lastTime = now
        if elapsed < 0 || elapsed > 0.25 {
            resetInput()
            publish()
            return false
        }
        samplePad()
        motion.advance(elapsed)
        publish()
        if exitRequested {
            exitRequested = false
            return true
        }
        return false
    }

    private func samplePad() {
        let list = GCController.controllers().filter { $0.extendedGamepad != nil }
        guard let controller = list.first(where: { ObjectIdentifier($0) == controllerID }) ?? list.first,
              let pad = controller.extendedGamepad else {
            connected = false
            if controllerID != nil {
                controllerID = nil
                if !touchOwned { resetInput() }
            }
            if touchOwned { motion.sample(touch.input, eligible: sourceReady) }
            return
        }
        connected = true
        let id = ObjectIdentifier(controller)
        if controllerID != id {
            controllerID = id
            if !touchOwned { resetInput() }
        }
        guard !touchOwned else { return }
        var keys = Set<Int>()
        for (i, pressed) in [pad.buttonB.isPressed, pad.buttonMenu.isPressed,
                             pad.leftShoulder.isPressed, pad.rightShoulder.isPressed, pad.buttonX.isPressed].enumerated()
            where pressed { keys.insert(i) }
        let input = V15AerospaceInput(drive: Double(pad.rightTrigger.value),
                                     slow: Double(pad.leftTrigger.value),
                                     lane: Double(pad.leftThumbstick.xAxis.value))
        if !menuArmed {
            if keys.isEmpty && input.neutral { menuArmed = true }
            motion.sample(.init(), eligible: false)
            return
        }
        let edges = keys.subtracting(oldKeys)
        oldKeys = keys
        if keys.count == 1 && edges.count == 1 {
            if edges.contains(0) { exitRequested = true; resetInput(); return }
            if edges.contains(1) { togglePause(); return }
            if edges.contains(4) { requestExhibits(); return }
            if edges.contains(2) || edges.contains(3) {
                let options = V15AerospaceRide.allCases
                let index = options.firstIndex(of: frame.ride) ?? 0
                select(options[(index + options.count + (edges.contains(2) ? -1 : 1)) % options.count])
                return
            }
        }
        motion.sample(input, eligible: sourceReady && !userPaused && keys.isEmpty)
    }

    private func publish() {
        let next = motion.frame
        if frame != next { frame = next }
    }
}

struct V15AerospacePanel: View {
    let chinese: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = V15AerospacePanelModel()
    @State private var showExhibits = false
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private func tr(_ english: String, _ zh: String) -> String { chinese ? zh : english }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            V15AerospaceSceneView(renderer: model.renderer, frame: model.frame).ignoresSafeArea()
            VStack(spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("NYC / AEROSPACE LAB").font(.caption.bold()).foregroundColor(.cyan)
                        Text(tr("Fictional scenic mobility preview", "虚构场景驾驶试验区"))
                            .font(.caption2)
                    }
                    Spacer()
                    if model.connected { Image(systemName: "gamecontroller.fill") }
                    Button { model.requestExhibits() } label: {
                        Label(tr("Exhibits", "参观"), systemImage: "building.2").font(.caption2.bold())
                            .frame(minHeight: 40)
                    }.accessibilityIdentifier("nyc.v15.aerospace.exhibits.open")
                    Button { model.togglePause() } label: {
                        Image(systemName: model.frame.paused ? "play.fill" : "pause.fill")
                            .frame(width: 44, height: 40)
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 40)
                    }
                }
                .buttonStyle(.bordered)
                HStack(spacing: 5) {
                    ForEach(V15AerospaceRide.allCases) { ride in
                        Button { model.select(ride) } label: {
                            Text(chinese ? ride.chinese : ride.title).font(.caption2.bold())
                                .lineLimit(2).frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                        .tint(model.frame.ride == ride ? .cyan : .white)
                    }
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "%.1f", model.frame.displayKPH))
                            .font(.system(size: 32, weight: .bold, design: .monospaced))
                        Text(tr("Game km/h", "游戏 km/h")).font(.caption)
                        ProgressView(value: model.frame.displayKPH,
                                     total: model.frame.ride.tuning.maxDisplayKPH).tint(.cyan)
                        Text(String(format: "%.2f km", model.frame.distance / 1000))
                            .font(.caption.monospacedDigit())
                    }.frame(width: 134).padding(10).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(model.sourceReady ? tr("Original LOD0", "原始 LOD0") : tr("Model unavailable", "模型未就绪"))
                            .font(.caption.bold()).foregroundColor(model.sourceReady ? .cyan : .orange)
                        Text(tr("Game tuning only", "游戏调校数据")).font(.caption2)
                        if !model.sourceReady { Text(model.sourceStatus).font(.caption2).lineLimit(2) }
                    }.padding(8).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
                }
                Spacer(minLength: 0)
                HStack {
                    hold("arrow.left", tr("Left", "左"), .left)
                    hold("arrow.right", tr("Right", "右"), .right)
                    Spacer()
                    hold("minus", tr("Slow", "减速"), .slow)
                    hold("plus", tr("Move", "前进"), .drive)
                }
                Text(tr("Game controls: RT move · LT slow · LS lateral · LB/RB ride · X exhibits · B exit",
                        "游戏操作：RT 前进 · LT 减速 · 左摇杆横移 · LB/RB 换载具 · X 参观 · B 返回"))
                    .font(.caption2).lineLimit(2)
            }
            .padding(10)
            .foregroundColor(.white)
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("nyc.v15.aerospace.panel")
        .onAppear { model.open(); model.setActive(phase == .active && !showExhibits) }
        .onDisappear { model.setActive(false) }
        .onChange(of: phase) { model.setActive($0 == .active && !showExhibits) }
        .onChange(of: model.exhibitRequested) { requested in
            if requested { showExhibits = true }
        }
        .fullScreenCover(isPresented: $showExhibits, onDismiss: {
            model.returnFromExhibits(active: phase == .active)
        }) {
            V15AerospaceExhibitPanel(chinese: chinese, close: { showExhibits = false })
        }
        .onReceive(timer) { _ in
            if !showExhibits && model.tick(ProcessInfo.processInfo.systemUptime) { dismiss() }
        }
    }

    private func hold(_ symbol: String, _ title: String, _ key: V15AerospaceTouchKey) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.headline)
            Text(title).font(.caption2.bold())
        }
        .frame(width: 70, height: 49)
        .background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in model.touchKey(key, held: true) }
            .onEnded { _ in model.touchKey(key, held: false) })
        .accessibilityLabel(title)
        .disabled(!model.sourceReady || model.frame.paused)
    }
}
