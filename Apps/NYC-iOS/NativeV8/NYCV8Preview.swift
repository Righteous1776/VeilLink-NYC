import SwiftUI
import UIKit
import MetalKit
import QuartzCore
import simd
import os

// Native 3D preview: original Manhattan massing, flat geographic road strips.
final class NYCV8PreviewModel: ObservableObject {
    @Published var status = "Initializing native Metal"
    private let lock = NSLock()
    private var input = SIMD2<Double>(0, 0)
    private var trimRequested = false
    private var cameraYaw: Float = 0
    func move(_ x: Double, _ z: Double) {
        lock.lock(); defer { lock.unlock() }
        input = SIMD2(x, z)
    }
    func requestTrim() { lock.lock(); trimRequested = true; lock.unlock() }
    func setYaw(_ yaw:Float) { lock.lock(); cameraYaw = yaw; lock.unlock() }
    func takeInput() -> (SIMD2<Double>, Bool, Float) {
        lock.lock(); defer { lock.unlock() }
        let result = (input, trimRequested,cameraYaw); trimRequested = false
        return result
    }
}

struct NYCV8PreviewScreen: View {
    @StateObject private var model = NYCV8PreviewModel()
    @Environment(\.scenePhase) private var phase
    @State private var knob = CGSize.zero
    @State private var yaw: Float = 0
    var body: some View {
        ZStack {
            NYCV8MetalView(model: model, paused: phase != .active).ignoresSafeArea()
            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NYC V8 / METAL LAB").font(.headline.monospaced())
                        Text("Original Manhattan massing — material parity pending").font(.caption)
                        Text(model.status).font(.caption.monospaced())
                    }
                    Spacer()
                    Slider(value:$yaw,in:-3.14159...3.14159).frame(width:120)
                        .onChange(of:yaw) { model.setYaw($0) }.accessibilityLabel("Orbit camera")
                    Button("Trim cache") { model.requestTrim() }.buttonStyle(.bordered)
                }
                Spacer()
                HStack {
                    ZStack {
                        Circle().fill(.black.opacity(0.65)).frame(width: 112,height: 112)
                        Circle().fill(.white.opacity(0.75)).frame(width: 42,height: 42).offset(knob)
                    }.contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            let x = value.translation.width, y = value.translation.height
                            let scale = max(1, hypot(x,y)/35)
                            knob = CGSize(width:x/scale,height:y/scale)
                            model.move(Double(knob.width/35),Double(knob.height/35))
                        }.onEnded { _ in resetInput() })
                    .accessibilityLabel("Move streaming observer")
                    Spacer()
                }
            }.padding(18).foregroundColor(.white)
        }
        .background(Color.black)
        .onChange(of: phase) { _ in resetInput() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in model.requestTrim() }
        .onDisappear { resetInput() }
        .preferredColorScheme(.dark)
    }
    private func resetInput() { knob = .zero; model.move(0,0) }
}

private struct NYCV8MetalView: UIViewRepresentable {
    let model: NYCV8PreviewModel
    let paused: Bool
    func makeCoordinator() -> NYCV8Renderer { NYCV8Renderer(model: model) }
    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame:.zero, device:MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red:0.045,green:0.06,blue:0.08,alpha:1)
        view.clearDepth = 1
        view.preferredFramesPerSecond = 30
        view.isPaused = paused
        context.coordinator.configure(view)
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) { view.isPaused = paused }
    static func dismantleUIView(_ view: MTKView, coordinator: NYCV8Renderer) {
        view.isPaused = true; view.delegate = nil
    }
}

private final class NYCV8Renderer: NSObject, MTKViewDelegate {
    private let model: NYCV8PreviewModel
    private let world = nyc_world_create()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var depth: MTLDepthStencilState?
    private var geoPipeline: MTLRenderPipelineState?
    private var lineStore: V8LineStore?
    private var massBuffer: MTLBuffer?
    private var massCount = 0
    private var lastVisible = Set<V8CellID>()
    private var trimmed = false
    private let frames = DispatchSemaphore(value: 2)
    private let drawLock = NSLock()
    private var lastTime: CFTimeInterval?
    private var lastReport: CFTimeInterval = 0
    private let logger = Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native")
    private var highestProofCount = 0
    private let proofLock = NSLock()
    private func logFirstMassing(_ instances:Int) {
        proofLock.lock(); defer { proofLock.unlock() }
        guard instances > highestProofCount && (highestProofCount == 0 || instances >= highestProofCount + 100 || (highestProofCount <= 100 && instances > 100)) else { return }
        highestProofCount = instances
        logger.notice("V8_MASSING_GPU_COMPLETED instances=\(instances,privacy:.public)")
    }
    init(model: NYCV8PreviewModel) { self.model = model; super.init() }
    deinit { nyc_world_destroy(world) }

    private func report(_ message: String) {
        DispatchQueue.main.async { [weak model] in model?.status = message }
    }
    func configure(_ view: MTKView) {
        guard world != nil, let device = view.device, let q = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vs = library.makeFunction(name:"nycV8Vertex"),
              let fs = library.makeFunction(name:"nycV8Fragment"),
              let geoVS = library.makeFunction(name:"nycV8MassVertex"),
              let geoFS = library.makeFunction(name:"nycV8MassFragment") else {
            report("FAIL: native core / Metal device / shader library unavailable"); return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vs; desc.fragmentFunction = fs
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        let dd = MTLDepthStencilDescriptor()
        dd.depthCompareFunction = .less; dd.isDepthWriteEnabled = true
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
            desc.vertexFunction = geoVS; desc.fragmentFunction = geoFS
            geoPipeline = try device.makeRenderPipelineState(descriptor:desc)
            depth = device.makeDepthStencilState(descriptor: dd)
            guard depth != nil else { report("FAIL: depth state"); return }
            let directory = Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
            guard FileManager.default.fileExists(atPath:directory.appendingPathComponent("world-massing.index.json").path) else {
                report("FAIL: offline NativeWorld massing pack missing"); return
            }
            lineStore = V8LineStore(directory:directory,budget:24*1024*1024,kind:.massing)
            queue = q; view.delegate = self
            report("Metal pipeline initialized; reading original massing pack")
        } catch { report("FAIL: pipeline \(error.localizedDescription)") }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        drawLock.lock(); defer { drawLock.unlock() }
        guard let world, let queue, let geoPipeline, let depth, let lineStore, let device = view.device,
              frames.wait(timeout:.now()) == .success else { return }
        var submitted = false
        defer { if !submitted { frames.signal() } }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        let dt = lastTime.map { now-$0 } ?? 1.0/30
        lastTime = now
        let (input, trim, yaw) = model.takeInput()
        if trim { nyc_world_trim(world); trimmed = true }
        let c = Double(cos(yaw)), s = Double(sin(yaw))
        nyc_world_step(world,input.x*c+input.y*s,-input.x*s+input.y*c,dt > 0.25 ? 1.0/30 : dt)
        let stats = nyc_world_stats(world)
        var tiles = [NYCTile](repeating:NYCTile(),count:Int(NYC_TILE_CAPACITY))
        let count = tiles.withUnsafeMutableBufferPointer {
            Int(nyc_world_copy_tiles(world,$0.baseAddress,UInt32($0.count)))
        }
        let demands = tiles.prefix(count).map {
            V8LineStore.Demand(id:V8CellID(x:$0.x,z:$0.z),priority:$0.state)
        }
        let snapshot = lineStore.reconcile(demands,trim:trimmed)
        let visible = Set(snapshot.chunks.map(\.id))
        var allocationError = false
        // Cross-cell instances share stable IDs. Draw once, even when several
        // intersecting cells are resident. Geometry is immutable in this pack.
        if visible != lastVisible {
            var seen = Set<UInt32>()
            var instances = [SIMD4<Float>]()
            for chunk in snapshot.chunks {
                for i in stride(from:0,to:chunk.vertices.count,by:3) {
                    let id = UInt32(chunk.vertices[i+2].x)
                    if seen.insert(id).inserted { instances.append(contentsOf:chunk.vertices[i..<i+3]) }
                }
            }
            if instances.isEmpty {
                massBuffer = nil; massCount = 0; lastVisible = visible
            } else {
                let buffer = instances.withUnsafeBufferPointer { ptr -> MTLBuffer? in
                    guard let base = ptr.baseAddress else { return nil }
                    return device.makeBuffer(bytes:base,length:ptr.count*MemoryLayout<SIMD4<Float>>.stride,options:.storageModeShared)
                }
                if let buffer {
                    massBuffer = buffer; massCount = instances.count/3; lastVisible = visible
                } else {
                    massBuffer = nil; massCount = 0; lastVisible.removeAll(); allocationError = true
                }
            }
        }
        let aspect = Float(max(1,view.drawableSize.width)/max(1,view.drawableSize.height))
        guard let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { return }
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(geoPipeline)
        var params = SIMD4<Float>(Float(stats.x),Float(stats.z),aspect,yaw)
        let count3D = massCount
        if let buffer = massBuffer, count3D > 0 {
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:count3D)
        }
        encoder.endEncoding()
        let shouldReport = now-lastReport >= 0.25
        if shouldReport { lastReport = now }
        let issue = snapshot.error ?? (allocationError ? "Metal buffer allocation failed" : nil)
        let detail = "instances \(count3D) / resident \(snapshot.resident) / I/O \(snapshot.pending) / CPU bytes \(snapshot.bytes)"
        let message = issue.map { "FAIL: \($0)" } ?? ((count3D > 0 ? "GPU submitted original massing / " : "No original massing yet / ") + detail)
        let hasLines = count3D > 0
        let semaphore = frames
        command.addCompletedHandler { [weak self] cb in
            defer { semaphore.signal() }
            if cb.status != .completed { self?.report("FAIL: GPU \(cb.error?.localizedDescription ?? "command error")") }
            else {
                if hasLines && issue == nil { self?.logFirstMassing(count3D) }
                if shouldReport { self?.report(hasLines && issue == nil ? message.replacingOccurrences(of:"GPU submitted",with:"GPU completed") : message) }
            }
        }
        command.present(drawable)
        submitted = true
        command.commit()
    }
}
