import SwiftUI
import UIKit
import MetalKit
import QuartzCore
import simd

// Developer fixture: draws logical streaming cells, not original city assets.
final class NYCV8PreviewModel: ObservableObject {
    @Published var status = "Initializing native Metal"
    private let lock = NSLock()
    private var input = SIMD2<Double>(0, 0)
    private var trimRequested = false
    func move(_ x: Double, _ z: Double) {
        lock.lock(); defer { lock.unlock() }
        input = SIMD2(x, z)
    }
    func requestTrim() { lock.lock(); trimRequested = true; lock.unlock() }
    func takeInput() -> (SIMD2<Double>, Bool) {
        lock.lock(); defer { lock.unlock() }
        let result = (input, trimRequested); trimRequested = false
        return result
    }
}

struct NYCV8PreviewScreen: View {
    @StateObject private var model = NYCV8PreviewModel()
    @Environment(\.scenePhase) private var phase
    @State private var knob = CGSize.zero
    var body: some View {
        ZStack {
            NYCV8MetalView(model: model, paused: phase != .active).ignoresSafeArea()
            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NYC V8 / METAL LAB").font(.headline.monospaced())
                        Text("Logical streaming cells — not NYC geometry").font(.caption)
                        Text(model.status).font(.caption.monospaced())
                    }
                    Spacer()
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
    private let frames = DispatchSemaphore(value: 2)
    private let drawLock = NSLock()
    private var lastTime: CFTimeInterval?
    private var lastReport: CFTimeInterval = 0
    init(model: NYCV8PreviewModel) { self.model = model; super.init() }
    deinit { nyc_world_destroy(world) }

    private func report(_ message: String) {
        DispatchQueue.main.async { [weak model] in model?.status = message }
    }
    func configure(_ view: MTKView) {
        guard world != nil, let device = view.device, let q = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vs = library.makeFunction(name:"nycV8Vertex"),
              let fs = library.makeFunction(name:"nycV8Fragment") else {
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
            depth = device.makeDepthStencilState(descriptor: dd)
            guard depth != nil else { report("FAIL: depth state"); return }
            queue = q; view.delegate = self
            report("Metal pipeline initialized; awaiting GPU submission")
        } catch { report("FAIL: pipeline \(error.localizedDescription)") }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        drawLock.lock(); defer { drawLock.unlock() }
        guard let world, let queue, let pipeline, let depth,
              frames.wait(timeout:.now()) == .success else { return }
        var submitted = false
        defer { if !submitted { frames.signal() } }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        let dt = lastTime.map { now-$0 } ?? 1.0/30
        lastTime = now
        let (input, trim) = model.takeInput()
        if trim { nyc_world_trim(world) }
        nyc_world_step(world,input.x,input.y,dt > 0.25 ? 1.0/30 : dt)
        let stats = nyc_world_stats(world)
        var tiles = [NYCTile](repeating:NYCTile(),count:Int(NYC_TILE_CAPACITY))
        let count = tiles.withUnsafeMutableBufferPointer {
            Int(nyc_world_copy_tiles(world,$0.baseAddress,UInt32($0.count)))
        }
        // Frame-owned inline data is copied by Metal; no dangling C++ pointers.
        var instances = tiles.prefix(count).map {
            SIMD4<Float>(Float(Double($0.x)*64-stats.x+32)/64,
                         Float(Double($0.z)*64-stats.z+32)/64,Float($0.state),0)
        }
        instances.append(SIMD4<Float>(0,0,0,1))
        var uniform = SIMD4<Float>(Float(max(1,view.drawableSize.width)/max(1,view.drawableSize.height)),0,0,0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBytes(&uniform,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
        instances.withUnsafeBufferPointer { buffer in
            if let p = buffer.baseAddress {
                encoder.setVertexBytes(p,length:buffer.count*MemoryLayout<SIMD4<Float>>.stride,index:0)
            }
        }
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:instances.count)
        encoder.endEncoding()
        let shouldReport = now-lastReport >= 0.25
        if shouldReport { lastReport = now }
        let message = "GPU completed / cells \(stats.count) / active \(stats.active) / pending \(stats.pending) / evicted \(stats.evicted)"
        let semaphore = frames
        command.addCompletedHandler { [weak self] cb in
            defer { semaphore.signal() }
            if cb.status != .completed { self?.report("FAIL: GPU \(cb.error?.localizedDescription ?? "command error")") }
            else if shouldReport { self?.report(message) }
        }
        command.present(drawable)
        submitted = true
        command.commit()
    }
}
