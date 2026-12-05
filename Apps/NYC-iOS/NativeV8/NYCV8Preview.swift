import SwiftUI
import UIKit
import Darwin
import MetalKit
import QuartzCore
import simd
import os
import UniformTypeIdentifiers

// Native 3D preview: original Manhattan massing, flat geographic road strips.
final class NYCV8PreviewModel: ObservableObject {
    @Published var status = "Initializing native Metal"
    @Published var phaseLabel = "boot"
    let journal=V8RuntimeJournal()
    let performance=V8PerformanceWindow()
    let frameGovernor=V10FrameGovernor()
    private var watchdog=V8StartupWatchdog()
    let checkpoint:V8ObserverCheckpoint?
    private let previous:V8RuntimeJournal.Snapshot?
    private static let checkpointKey="NYC.V8.observer.v1"
    private static let journalKey="NYC.V8.journal.v1"
    private static let ownerKey="NYC.V8.journal.owner"
    static func savedCheckpoint()->V8ObserverCheckpoint? {
        V8ObserverCheckpoint.decode(UserDefaults.standard.data(forKey:checkpointKey))
    }
    init(checkpoint:V8ObserverCheckpoint?=nil) {
        self.checkpoint=checkpoint
        soundLabel=soundEnabled ? "Sound: On":"Sound: Off"
        mobility.yaw=Float(checkpoint?.yaw ?? 0)
        if let data=UserDefaults.standard.data(forKey:Self.journalKey),data.count<=256*1024 {
            previous=try? JSONDecoder().decode(V8RuntimeJournal.Snapshot.self,from:data)
        }else{previous=nil}
        UserDefaults.standard.set(journal.session,forKey:Self.ownerKey)
        journal.record("launch",checkpoint == nil ? "fresh observer" : "explicit observer restore")
        persist()
    }
    // Called on main. A retired session cannot overwrite its successor.
    func persist(checkpoint next:V8ObserverCheckpoint?=nil,scope:UInt64?=nil) {
        guard UserDefaults.standard.string(forKey:Self.ownerKey)==journal.session,scope.map({journal.accepts($0)}) ?? true else{return}
        let snapshot=journal.snapshot()
        phaseLabel=snapshot.phase.rawValue
        V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
        if let bytes=try? JSONEncoder().encode(snapshot),bytes.count<=256*1024 {
            UserDefaults.standard.set(bytes,forKey:Self.journalKey)
        }
        if let next,next.valid,let bytes=try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(bytes,forKey:Self.checkpointKey)
        }
    }
    func lifecycle(active:Bool) {
        if !active {performance.reset();frameGovernor.resetCadence()}
        if !active {_ = watchdog.sample(now:ProcessInfo.processInfo.systemUptime,active:false,ready:false)}
        if active {journal.resume()}else{journal.transition(.suspended)}
        persist()
    }
    func checkStartup(active:Bool) {
        let snapshot=journal.snapshot()
        guard snapshot.phase != .failed else{return}
        if watchdog.sample(now:ProcessInfo.processInfo.systemUptime,active:active,ready:snapshot.firstFrameMS != nil),journal.expireStartup(){
            let message="Startup timeout: no qualifying frame after 60 active seconds"
            status="FAIL: "+message
            Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native").error("V8_RUNTIME_FAILURE session=\(self.journal.session,privacy:.public) reason=\(message,privacy:.public)")
            persist()
        }
    }
    func exportData() throws -> Data {
        struct Export:Encodable {
            let schema:Int
            let current:V8RuntimeJournal.Snapshot
            let previous:V8RuntimeJournal.Snapshot?
            let diagnostics:V8RuntimeJournal.Diagnostics
            let diagnosticsStorageError:String?
            let observer:V8ObserverCheckpoint?
            let performance:V8PerformanceWindow.Summary
            let cadence:V10FrameGovernor.Snapshot
            let device:DeviceInfo
        }
        struct DeviceInfo:Encodable {
            let model,systemVersion,bundleID,version,build,commit:String
            let physicalMemory:UInt64
            let maximumFramesPerSecond:Int
        }
        let info=Bundle.main.infoDictionary ?? [:]
        var machine=utsname();uname(&machine)
        let model=withUnsafeBytes(of:&machine.machine){raw in String(decoding:raw.prefix(while:{$0 != 0}),as:UTF8.self)}
        let device=DeviceInfo(model:model,systemVersion:UIDevice.current.systemVersion,
            bundleID:Bundle.main.bundleIdentifier ?? "unknown",version:info["CFBundleShortVersionString"] as? String ?? "unknown",
            build:info["CFBundleVersion"] as? String ?? "unknown",commit:info["NYCBuildCommit"] as? String ?? "unrecorded",
            physicalMemory:ProcessInfo.processInfo.physicalMemory,maximumFramesPerSecond:UIScreen.main.maximumFramesPerSecond)
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        return try encoder.encode(Export(schema:1,current:journal.snapshot(),previous:previous,diagnostics:journal.diagnosticSnapshot(),diagnosticsStorageError:V12DiagnosticArchive.shared.error(),observer:Self.savedCheckpoint(),performance:performance.snapshot(),cadence:frameGovernor.snapshot(),device:device))
    }
    private let lock = NSLock()
    private var mobility = V10MobilityState()
    private var trimRequested = false
    @Published private(set) var activeMode: V10MobilityMode = .orbit
    @Published private(set) var requestedMode: V10MobilityMode?
    @Published private(set) var firstPerson = false
    @Published private(set) var mobilityStatus = ""
    private var timeMode:V9TimeMode = .golden
    @Published var timeLabel="Golden · 17:45"
    func setTime(_ mode:V9TimeMode){lock.lock();timeMode=mode;lock.unlock();timeLabel=mode.label}
    private var weatherMode:V12WeatherMode = .automatic
    @Published private(set) var weatherLabel="Automatic weather"
    func setWeather(_ mode:V12WeatherMode){lock.lock();weatherMode=mode;lock.unlock();weatherLabel=mode.label}
    func environmentSelection()->(V9TimeMode,V12WeatherMode) {lock.lock();defer{lock.unlock()};return (timeMode,weatherMode)}
    private var soundEnabled=UserDefaults.standard.object(forKey:"NYC.V12.sound") as? Bool ?? true
    @Published private(set) var soundLabel="Sound"
    func toggleSound(){
        lock.lock();soundEnabled.toggle();let value=soundEnabled;lock.unlock()
        UserDefaults.standard.set(value,forKey:"NYC.V12.sound")
        soundLabel=value ? "Sound: On":"Sound: Off"
    }
    func wantsSound()->Bool{lock.lock();defer{lock.unlock()};return soundEnabled}
    @Published var speedKPH=0
    @Published var altitude=0
    @Published var flightVertical=0.0
    @Published var flightStatus="Ready"
    @Published var mapPose=V10MapPose()
    func requestMode(_ mode: V10MobilityMode) {
        lock.lock(); mobility.request(mode); let snapshot=mobility; lock.unlock()
        // Do not publish while holding the render/input lock.
        activeMode=snapshot.active; requestedMode=snapshot.pending; firstPerson=snapshot.firstPerson
        mobilityStatus = requestedMode == nil ? "" : "Checking spawn…"
    }
    func resolveMode(_ mode: V10MobilityMode, generation: UInt64, decision: V10TransitionDecision, heading: Double) -> Bool {
        lock.lock()
        let accepted = mobility.resolve(mode, generation:generation, decision:decision, heading:heading)
        lock.unlock()
        guard accepted else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let snapshot = self.mobility
            self.lock.unlock()
            guard snapshot.generation == generation else { return }
            self.activeMode = snapshot.active
            self.requestedMode = snapshot.pending
            self.firstPerson = snapshot.firstPerson
            if case .reject(let reason) = decision { self.mobilityStatus = reason }
            else { self.mobilityStatus = "" }
        }
        return decision == .accept
    }
    func pedal(accelerator: Bool, held: Bool, mode: V10MobilityMode) {
        lock.lock(); defer { lock.unlock() }
        mobility.pedal(accelerator, held:held, mode:mode)
    }
    func releaseControls() { lock.lock(); mobility.release(); lock.unlock() }
    func cancelPendingControls(){
        lock.lock();mobility.cancelPending();let snapshot=mobility;lock.unlock()
        activeMode=snapshot.active;requestedMode=nil;firstPerson=snapshot.firstPerson;mobilityStatus=""
    }
    func resetLook() { lock.lock(); mobility.look=0; lock.unlock() }
    func lookDelta(_ delta: Float, mode: V10MobilityMode) {
        lock.lock(); defer { lock.unlock() }
        guard mobility.active == mode, mobility.pending == nil, delta.isFinite else { return }
        if mode == .orbit || mode == .walk { mobility.yaw = (mobility.yaw + delta).remainder(dividingBy:2 * .pi) }
        else { mobility.look = max(-1.55,min(1.55,mobility.look + delta)) }
    }
    func togglePerspective() {
        lock.lock()
        if mobility.active != .orbit && mobility.pending == nil { mobility.firstPerson.toggle() }
        let next=mobility.firstPerson
        lock.unlock()
        firstPerson=next
    }
    func move(_ x: Double, _ z: Double, mode: V10MobilityMode) {
        lock.lock(); defer { lock.unlock() }; mobility.move(x,z,mode:mode)
    }
    func requestTrim() { lock.lock(); trimRequested = true; lock.unlock() }
    func inputSnapshot()->V10MobilityState {lock.lock();defer{lock.unlock()};return mobility}
    func takeInput() -> (V10MobilityState, Bool) {
        lock.lock(); defer { lock.unlock() }
        let result = (mobility,trimRequested); trimRequested=false
        return result
    }
}

private struct V8JSONDocument:FileDocument {
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct NYCV8PreviewScreen: View {
    @State private var checkpoint=ProcessInfo.processInfo.arguments.contains("--nyc-v8-resume") ? NYCV8PreviewModel.savedCheckpoint():nil
    @State private var identity=UUID()
    var body:some View {
        NYCV8SessionScreen(checkpoint:checkpoint){resume in
            checkpoint=resume ? NYCV8PreviewModel.savedCheckpoint():nil
            identity=UUID()
        }.id(identity)
    }
}
private struct NYCV8SessionScreen: View {
    @StateObject private var model:NYCV8PreviewModel
    let restart:(Bool)->Void
    @State private var exporting=false
    @State private var document=V8JSONDocument()
    init(checkpoint:V8ObserverCheckpoint?,restart:@escaping(Bool)->Void){
        _model=StateObject(wrappedValue:NYCV8PreviewModel(checkpoint:checkpoint))
        self.restart=restart
    }
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @StateObject private var map=V10OfflineMap()
    private var mode: V10MobilityMode { model.activeMode }
    private var driving: Bool { mode == .sedan }
    private var walking: Bool { mode == .walk }
    private var rideMode: UInt32 { mode.rideCode }
    private var poweredControls: Bool { mode.powered }
    @State private var lastLookTranslation: Float = 0
    @State private var mapOpen=false
    @State private var diagnostics=false
    @State private var profile=V10CacheProfile.selected
    @State private var controlEpoch=0
    private var paused:Bool {phase != .active || mapOpen || exporting}
    var body:some View {
        GeometryReader{geometry in
        let layout=V10HUDLayout(width:geometry.size.width,height:geometry.size.height)
        ZStack {
            NYCV8MetalView(model:model,paused:paused).ignoresSafeArea()
            Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                .gesture(DragGesture(minimumDistance:4).onChanged{value in
                    let translation=Float(value.translation.width)
                    model.lookDelta(-(translation-lastLookTranslation)*0.006,mode:mode)
                    lastLookTranslation=translation
                }.onEnded{_ in lastLookTranslation=0})
            VStack(spacing:layout.spacing){
                HStack(alignment:.top,spacing:10){
                    V10Glass{
                        HStack(spacing:8){
                            Text("NY").font(.system(size:12,weight:.heavy)).foregroundColor(.black).frame(width:30,height:30).background(Color.yellow,in:Circle())
                            VStack(alignment:.leading,spacing:2){Text("NEW YORK").font(.system(size:13,weight:.bold));Text(model.phaseLabel.uppercased()).font(.system(size:9,weight:.medium)).foregroundColor(.white.opacity(0.65)).accessibilityIdentifier("nyc.runtime.phase")}
                        }
                    }
                    Spacer()
                    V10Glass{
                        HStack(spacing:2){
                            Menu{
                                ForEach(V9TimeMode.allCases,id:\.rawValue){mode in Button(mode.label){model.setTime(mode)}}
                                Divider()
                                Menu("Weather · "+model.weatherLabel){
                                    ForEach(V12WeatherMode.allCases,id:\.rawValue){weather in Button(weather.label){model.setWeather(weather)}}
                                }
                            }label:{
                                if layout.compact {Image(systemName:"sun.max").frame(minWidth:44,minHeight:44)}
                                else {Label(model.timeLabel,systemImage:"sun.max").font(.caption2).frame(minHeight:44)}
                            }.accessibilityIdentifier("nyc.time")
                            Button{openMap()}label:{Image(systemName:"map")}.accessibilityLabel("Open map").accessibilityIdentifier("nyc.map.open")
                            Button{model.resetLook();V10HUDMotion.feedback()}label:{Image(systemName:"viewfinder")}.accessibilityLabel("Center camera")
                            Button{model.togglePerspective();V10HUDMotion.feedback()}label:{Text(model.firstPerson ? "1P":"3P").font(.caption.bold())}.disabled(mode == .orbit || model.requestedMode != nil).accessibilityLabel("Toggle camera perspective").accessibilityValue(model.firstPerson ? "1P":"3P").accessibilityIdentifier("nyc.camera")
                            Menu {
                                Button(diagnostics ? "Hide diagnostics":"Show diagnostics"){diagnostics.toggle()}
                                Menu("World cache (restart to apply)") {
                                    ForEach(V10CacheProfile.allCases,id:\.rawValue){p in Button(p.label){profile=p;UserDefaults.standard.set(p.rawValue,forKey:V10CacheProfile.key)}}
                                }
                                Button(model.soundLabel){model.toggleSound()}
                                Button("Trim cache"){model.requestTrim()}
                                Button("Export black box"){do{resetInput(cancel:true);document=V8JSONDocument(data:try model.exportData());exporting=true}catch{model.status="FAIL: export "+error.localizedDescription}}
                                Button("Resume saved observer"){resetInput();restart(true)}.disabled(NYCV8PreviewModel.savedCheckpoint()==nil)
                                Button("Restart from origin"){resetInput();restart(false)}
                            }label:{Image(systemName:"ellipsis.circle").frame(minWidth:44,minHeight:44)}.accessibilityIdentifier("nyc.settings")
                        }.font(.system(size:17,weight:.medium)).buttonStyle(V10HUDButtonStyle())
                    }
                }
                HStack(alignment:.top){
                    Button{openMap()}label:{
                        VStack(alignment:.leading,spacing:4){
                            Text(map.street(model.mapPose)).font(.system(size:11,weight:.bold)).lineLimit(1)
                            V10MapCanvas(map:map,pose:model.mapPose,center:SIMD2(model.mapPose.x,model.mapPose.z),scale:0.34)
                                .frame(width:layout.mapWidth,height:layout.mapHeight).clipShape(RoundedRectangle(cornerRadius:10))
                        }.padding(6).background(.black.opacity(0.64),in:RoundedRectangle(cornerRadius:13))
                    }.buttonStyle(.plain).accessibilityLabel("Open offline city map").accessibilityIdentifier("nyc.map.minimap")
                    Spacer()
                    if map.waypoint != nil {V10Glass{VStack(alignment:.leading,spacing:3){Text(map.navigationText).font(.caption2).lineLimit(2);if let meters=map.remainingMeters{Text(meters>=1000 ? String(format:"%.1f km",Double(meters)/1000):"\(meters) m").font(.system(size:16,weight:.bold))}}.frame(maxWidth:150)}}
                    if walking{V10Glass{VStack(alignment:.trailing,spacing:3){Text("PEDESTRIAN").font(.caption2);Text("Push stick fully to run").font(.caption2).foregroundColor(.white.opacity(0.7))}}}
                    if poweredControls{V10Glass{VStack(alignment:.trailing,spacing:1){Text(rideMode==3 ? "HELICOPTER":rideMode==1 ? "BICYCLE":rideMode==2 ? "MOTORCYCLE":"SEDAN").font(.caption2).foregroundColor(.white.opacity(0.65));HStack(alignment:.firstTextBaseline,spacing:4){Text("\(Int(Double(model.speedKPH)*0.621371))").font(.system(size:34,weight:.bold,design:.rounded));Text("MPH").font(.caption2)}
                            if rideMode==3 {Text("ALT \(model.altitude) m").font(.system(size:16,weight:.bold));Text(String(format:"V/S %+.1f m/s",model.flightVertical)).font(.caption2);Text(model.flightStatus).font(.caption2).foregroundColor(.yellow).lineLimit(1)}
                        }}}
                }
                Spacer(minLength:0)
                if !model.mobilityStatus.isEmpty {
                    HStack(spacing:6){
                        if model.requestedMode != nil {ProgressView().tint(.yellow).scaleEffect(0.7)}
                        Text(model.mobilityStatus).font(.caption2.bold()).accessibilityIdentifier("nyc.mobility.message")
                    }.padding(7).background(.black.opacity(0.8),in:Capsule()).allowsHitTesting(false)
                     .accessibilityIdentifier("nyc.mobility.status").transition(.opacity)
                }
                if diagnostics || model.status.hasPrefix("FAIL:"){
                    Text(model.status).font(.system(size:9,design:.monospaced)).lineLimit(3).padding(6).background(.black.opacity(0.7),in:RoundedRectangle(cornerRadius:8)).allowsHitTesting(false)
                }
                HStack(alignment:.bottom,spacing:layout.spacing){
                    V10TouchStick(driving:mode.groundVehicle,size:layout.stick){ [mode] x,z in model.move(x,z,mode:mode) }.id("stick-\(mode.rawValue)-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                    Spacer(minLength:0)
                    V10Glass{
                        LazyVGrid(columns:Array(repeating:GridItem(.fixed(layout.modeSize),spacing:4),count:layout.modeColumns),spacing:4){
                            ForEach(V10MobilityMode.allCases,id:\.rawValue){candidate in
                                modeButton(candidate,selected:mode==candidate,pending:model.requestedMode==candidate){resetInput();model.requestMode(candidate)}
                            }
                        }.frame(width:layout.modeWidth)
                    }
                    Spacer(minLength:0)
                    if poweredControls {
                        V10TouchPedal(title:rideMode==3 ? "DOWN":rideMode==0 ? "BRAKE / REV":"BRAKE",icon:rideMode==3 ? "arrow.down":"stop.fill",width:layout.pedalWidth,height:layout.pedalHeight){ [mode] in model.pedal(accelerator:false,held:$0,mode:mode) }.id("brake-\(mode.rawValue)-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                        V10TouchPedal(title:rideMode==3 ? "UP":rideMode==1 ? "PEDAL":"GAS",icon:"arrow.up",width:layout.pedalWidth,height:layout.pedalHeight){ [mode] in model.pedal(accelerator:true,held:$0,mode:mode) }.id("gas-\(mode.rawValue)-\(controlEpoch)").disabled(model.requestedMode != nil || paused)
                    }else{Color.clear.frame(width:2*layout.pedalWidth+layout.spacing,height:1).allowsHitTesting(false)}
                }
            }.padding(.horizontal,layout.padding).padding(.vertical,layout.spacing).foregroundColor(.white)
             .allowsHitTesting(!paused).accessibilityHidden(mapOpen)
        }
        }
        .background(Color.black)
        .onAppear{map.load()}
        .onChange(of:model.mapPose){pose in map.update(pose)}
        .onChange(of:phase){value in resetInput(cancel:true);model.lifecycle(active:value == .active)}
        .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()){_ in model.checkStartup(active:!paused)}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in model.requestTrim()}
        .onDisappear{resetInput(cancel:true);model.lifecycle(active:false)}
        .overlay {
            if mapOpen {V10FullMap(map:map,pose:model.mapPose){closeMap()}.background(Color.black).ignoresSafeArea().transition(.opacity).zIndex(1)}
        }
        .onChange(of:mapOpen){_ in resetInput(cancel:true)}
        .onChange(of:exporting){_ in resetInput(cancel:true)}
        .onChange(of:mode){_ in lastLookTranslation=0;V10HUDMotion.feedback(.medium)}
        .onChange(of:model.mobilityStatus){message in
            if !message.isEmpty && model.requestedMode==nil{UINotificationFeedbackGenerator().notificationOccurred(.warning)}
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"NYC-blackbox"){result in if case .failure(let error)=result{model.status="Export: "+error.localizedDescription}}
        .preferredColorScheme(.dark)
    }
    private func modeButton(_ candidate:V10MobilityMode,selected:Bool,pending:Bool,action:@escaping()->Void)->some View {
        Button(action:action){
            ZStack{
                RoundedRectangle(cornerRadius:11).fill(selected ? Color.yellow:Color.clear)
                if pending{RoundedRectangle(cornerRadius:11).strokeBorder(Color.yellow,lineWidth:1.5)}
                if pending{ProgressView().tint(.yellow).scaleEffect(0.8)}
                else{Image(systemName:candidate.icon).font(.system(size:17,weight:.semibold)).foregroundColor(selected ? .black:.white)}
            }.frame(width:44,height:44)
        }.buttonStyle(V10HUDButtonStyle()).accessibilityLabel(candidate.label)
         .accessibilityIdentifier("nyc.mode."+candidate.rawValue)
         .accessibilityValue(selected ? "Selected":pending ? "Pending":"Available")
         .animation(V10HUDMotion.selection(reduced),value:selected)
         .disabled(rideMode==3 && model.altitude>1 && !selected)
    }
    private func openMap(){resetInput(cancel:true);V10HUDMotion.feedback();withAnimation(V10HUDMotion.overlay(reduced)){mapOpen=true}}
    private func closeMap(){resetInput(cancel:true);withAnimation(V10HUDMotion.overlay(reduced)){mapOpen=false}}
    private func resetInput(cancel:Bool=false){
        if cancel{model.cancelPendingControls()}else{model.releaseControls()}
        lastLookTranslation=0;controlEpoch &+= 1
    }
}

// Record actual UIKit orientation and layout independently of simctl pixels.
private final class NYCV8LandscapeView: MTKView {
    private let layoutLog=Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native")
    var runtimeSession=""
    private var lastLayout=""
    private var requested=false
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { requested=false; return }
        DispatchQueue.main.async { [weak self] in self?.requestLandscape() }
    }
    private func requestLandscape() {
        guard let scene=window?.windowScene else { return }
        if #available(iOS 16.0,*), !scene.interfaceOrientation.isLandscape, !requested {
            requested=true
            window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations:.landscapeRight)) { [weak self] error in
                self?.layoutLog.error("V8_LANDSCAPE_REQUEST_FAILED \(error.localizedDescription,privacy:.public)")
            }
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let scene=window?.windowScene else { return }
        let width=Int(bounds.width),height=Int(bounds.height),orientation=scene.interfaceOrientation.rawValue
        guard width>0 && height>0 else { return }
        let key="\(width)x\(height):\(orientation)"
        if key != lastLayout {
            lastLayout=key
            layoutLog.notice("V8_LAYOUT session=\(self.runtimeSession,privacy:.public) width=\(width,privacy:.public) height=\(height,privacy:.public) orientation=\(orientation,privacy:.public)")
        }
    }
}
private struct NYCV8MetalView: UIViewRepresentable {
    let model: NYCV8PreviewModel
    let paused: Bool
    func makeCoordinator() -> NYCV8Renderer { NYCV8Renderer(model: model) }
    func makeUIView(context: Context) -> MTKView {
        let view = NYCV8LandscapeView(frame:.zero, device:MTLCreateSystemDefaultDevice())
        view.runtimeSession=model.journal.session
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red:0.045,green:0.06,blue:0.08,alpha:1)
        view.clearDepth = 1
        view.preferredFramesPerSecond = 30
        context.coordinator.setSimulationPaused(paused)
        view.isPaused = paused
        context.coordinator.configure(view)
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) {
        if paused { view.isPaused = true }
        context.coordinator.setSimulationPaused(paused)
        if !paused { view.isPaused = false }
    }
    static func dismantleUIView(_ view: MTKView, coordinator: NYCV8Renderer) {
        view.isPaused = true; view.delegate = nil
        coordinator.setSimulationPaused(true)
    }
}

private final class NYCV8Renderer: NSObject, MTKViewDelegate {
    private let model: NYCV8PreviewModel
    private let world = nyc_world_create()
    // Explicit simulator diagnostic only; normal game spawn and inputs unchanged.
    private let libertyCapture=ProcessInfo.processInfo.arguments.contains("--nyc-v11-liberty-capture")
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var depth: MTLDepthStencilState?
    private var geoPipeline: MTLRenderPipelineState?
    private var lineStore: V8LineStore?
    private var staticStore: V8LineStore?
    private var sceneryStore: V8LineStore?
    private var skylineStore:V8LineStore?
    private var streetStore:V8LineStore?
    private var furnitureRenderer:V9FurnitureRenderer?
    private var streetBuffers=[V8CellID:MTLBuffer]()
    private var skylineBuffer:MTLBuffer?
    private var skylineCount=0
    private var lastSkylineVisible=Set<V8CellID>()
    private var nearIDs=Set<UInt32>()
    private var boroughRenderer:V8BoroughRenderer?
    private var terrainRenderer:V8TerrainRenderer?
    private var sceneryBuffers=[V8CellID:MTLBuffer]()
    private var staticPipeline: MTLRenderPipelineState?
    private var attributePipeline:MTLRenderPipelineState?
    private var materialPipeline:MTLRenderPipelineState?
    private var harborPipeline:MTLRenderPipelineState?
    private var urbanEnvironment:V11UrbanEnvironment?
    private let staticMaterials=V11MaterialBinding()
    private let sceneryMaterials=V11MaterialBinding()
    private var staticAttributeBuffers=[V8CellID:MTLBuffer]()
    private var sceneryAttributeBuffers=[V8CellID:MTLBuffer]()
    private var skyPipeline:MTLRenderPipelineState?
    private var skyDepth:MTLDepthStencilState?
    private var shadows:V9ShadowRenderer?
    private var hdr:V9HDRRenderer?
    private var staticBuffers = [V8CellID:MTLBuffer]()
    private var massBuffer: MTLBuffer?
    private var massCount = 0
    private var lastVisible = Set<V8CellID>()
    private var pressure=V8PressurePolicy()
    private let cacheProfile=V10CacheProfile.selected
    private var memoryPolicy=V10MemoryPolicy()
    private var expandedCache=false
    private var memorySampleTime:Double = -100
    private var memoryHeadroom:UInt64=0
    private var lastMetricLog:CFTimeInterval=0
    private func logFrameMetrics(cpu:Double,gpu:Double,cache:Int,buffers:Int,pressure:UInt32,thermal:Int,candidates:Int,visible:Int) {
        logger.notice("V8_FRAME_METRICS session=\(self.model.journal.session,privacy:.public) cpu_ms=\(cpu,privacy:.public) gpu_ms=\(gpu,privacy:.public) cache_bytes=\(cache,privacy:.public) buffer_bytes=\(buffers,privacy:.public) pressure=\(pressure,privacy:.public) thermal=\(thermal,privacy:.public) candidates=\(candidates,privacy:.public) visible=\(visible,privacy:.public)")
    }
    private let physics = V8PhysicsBridge()
    private var physicsInbox=V12PhysicsInbox()
    private var candidatePhysicsError:String?
    private var previousMode: V10MobilityMode = .orbit
    private var cameraRig = V10CameraRig()
    private var personRenderer:V10PersonRenderer?
    private var actorRenderer:V8ActorRenderer?
    private var actorSimulation:V12ActorSimulation?
    private var treeRenderer:V9TreeRenderer?
    private let frames = DispatchSemaphore(value: 2)
    private let drawLock = NSLock()
    private var lastTime: CFTimeInterval?
    private var simulationPaused=false
    private var healthTimer:DispatchSourceTimer?
    private var worldAuthority=V12WorldAuthority()
    private var parkedSedan:V12ParkedSedan?
    private var lastWorldLog:CFTimeInterval=0
    private var actorRevision:UInt64?
    private var authorityParked:V12ParkedSedan?
    private var authorityObserver:SIMD2<Double>?
    func setSimulationPaused(_ paused:Bool) {
        drawLock.lock();defer{drawLock.unlock()}
        guard simulationPaused != paused else{return}
        simulationPaused=paused;model.journal.setSurfacePaused(paused);lastTime=nil;worldAuthority.resetFraction();actorSimulation?.resetFraction()
        simulationCadence.reset();latestSimulation=nil;physicsInbox.reset()
        if paused {audio.setActive(false);audioMixer.reset();audioElapsed=0}
    }
    private var cycleElapsed:Double=0
    private var weather=V12Weather()
    private let audio:V12CityAudio
    private var audioMixer=V12AudioMixer()
    private var audioElapsed=0.0
    private var previousTimeMode:V9TimeMode = .golden
    private var streetLights:V9StreetLights?
    private var lastReport: CFTimeInterval = 0
    private let logger = Logger(subsystem:"com.zeostudio.VeilLinkNYC",category:"V8Native")
    private var highestProofCount = 0
    private let proofLock = NSLock()
    private func logFirstMassing(_ instances:Int) {
        proofLock.lock(); defer { proofLock.unlock() }
        guard instances > highestProofCount && (highestProofCount == 0 || instances >= highestProofCount + 100 || (highestProofCount <= 100 && instances > 100)) else { return }
        highestProofCount = instances
        logger.notice("V8_MASSING_GPU_COMPLETED session=\(self.model.journal.session,privacy:.public) instances=\(instances,privacy:.public)")
    }
    private var highestStaticProof = 0
    private func logStatic(_ count:Int) {
        proofLock.lock(); defer { proofLock.unlock() }
        guard count > highestStaticProof && (highestStaticProof == 0 || count >= highestStaticProof+100 || (highestStaticProof <= 100 && count > 100)) else { return }
        highestStaticProof=count
        logger.notice("V8_STATIC_GPU_COMPLETED session=\(self.model.journal.session,privacy:.public) triangles=\(count,privacy:.public)")
    }
    init(model: NYCV8PreviewModel) {
        self.model = model; self.parkedSedan=model.checkpoint?.parked; self.audio=V12CityAudio(journal:model.journal); super.init()
        let timer=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"nyc.native.health",qos:.utility))
        timer.schedule(deadline:.now()+1,repeating:1,leeway:.milliseconds(100))
        timer.setEventHandler{[weak self] in
            guard let self,self.model.journal.checkGPUStall(now:ProcessInfo.processInfo.systemUptime) else{return}
            self.audio.setActive(false)
            // No fabricated completion or semaphore signal; fail closed.
            let message="GPU stall: no command completion for 15 active seconds"
            self.logger.error("V8_RUNTIME_FAILURE session=\(self.model.journal.session,privacy:.public) reason=\(message,privacy:.public)")
            V12DiagnosticArchive.shared.submit(self.model.journal.diagnosticSnapshot())
            self.report("FAIL: "+message)
            DispatchQueue.main.async{[weak model=self.model] in model?.persist()}
        }
        healthTimer=timer;timer.resume()
    }
    deinit { simulationTimer?.cancel();healthTimer?.cancel();audio.setActive(false);nyc_world_destroy(world) }

    private func report(_ message: String,scope:UInt64?=nil) {
        DispatchQueue.main.async { [weak model] in
            guard let model,scope.map({model.journal.accepts($0)}) ?? true else{return}
            if model.journal.snapshot().phase == .failed && !message.hasPrefix("FAIL:"){return}
            model.status=message
        }
    }
    private func fatal(_ message:String) {
        audio.setActive(false)
        model.journal.transition(.failed,detail:message)
        logger.error("V8_RUNTIME_FAILURE session=\(self.model.journal.session,privacy:.public) reason=\(message,privacy:.public)")
        report("FAIL: "+message)
        DispatchQueue.main.async{[weak model] in model?.persist()}
    }
    func configure(_ view: MTKView) {
        logger.notice("V8_RUNTIME_SESSION session=\(self.model.journal.session,privacy:.public)")
        model.journal.transition(.metal)
        if libertyCapture {
            guard let world,nyc_world_restore_observer(world,-1236.689,8843.564) != 0 else{fatal("Liberty diagnostic observer");return}
        }else if let checkpoint=model.checkpoint {
            guard let world,nyc_world_restore_observer(world,checkpoint.x,checkpoint.z) != 0 else {
                fatal("Invalid observer checkpoint");return
            }
            model.journal.record("restore","x=\(checkpoint.x) z=\(checkpoint.z)")
            logger.notice("V8_RUNTIME_RESTORE session=\(self.model.journal.session,privacy:.public) x=\(checkpoint.x,privacy:.public) z=\(checkpoint.z,privacy:.public)")
        }
        guard world != nil, let device = view.device, let q = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vs = library.makeFunction(name:"nycV8Vertex"),
              let fs = library.makeFunction(name:"nycV8Fragment"),
              let geoVS = library.makeFunction(name:"nycV8MassVertex"),
              let geoFS = library.makeFunction(name:"nycV8MassFragment"),
              let staticVS = library.makeFunction(name:"nycV8StaticVertex"),
              let staticFS = library.makeFunction(name:"nycV8StaticFragment"),
              let attributeVS=library.makeFunction(name:"nycV11AttributeVertex"),
              let materialVS=library.makeFunction(name:"nycV11MaterialVertex"),
              let materialFS=library.makeFunction(name:"nycV11MaterialFragment"),
              let harborFS=library.makeFunction(name:"nycV11HarborFragment"),
              let skyVS=library.makeFunction(name:"nycV9SkyVertex"),
              let skyFS=library.makeFunction(name:"nycV9SkyFragment") else {
            fatal("native core / Metal device / shader library unavailable"); return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vs; desc.fragmentFunction = fs
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        let dd = MTLDepthStencilDescriptor()
        dd.depthCompareFunction = .less; dd.isDepthWriteEnabled = true
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
            desc.vertexFunction = geoVS; desc.fragmentFunction = geoFS
            geoPipeline = try device.makeRenderPipelineState(descriptor:desc)
            desc.vertexFunction = staticVS; desc.fragmentFunction = staticFS
            staticPipeline = try device.makeRenderPipelineState(descriptor:desc)
            desc.vertexFunction=attributeVS
            attributePipeline=try device.makeRenderPipelineState(descriptor:desc)
            desc.vertexFunction=materialVS;desc.fragmentFunction=materialFS
            materialPipeline=try device.makeRenderPipelineState(descriptor:desc)
            desc.vertexFunction=staticVS;desc.fragmentFunction=harborFS
            harborPipeline=try device.makeRenderPipelineState(descriptor:desc)
            desc.vertexFunction=skyVS;desc.fragmentFunction=skyFS
            skyPipeline=try device.makeRenderPipelineState(descriptor:desc)
            shadows=try V9ShadowRenderer(device:device,library:library)
            hdr=try V9HDRRenderer(device:device,library:library,output:view.colorPixelFormat)
            let sd=MTLDepthStencilDescriptor();sd.depthCompareFunction = .always;sd.isDepthWriteEnabled=false
            skyDepth=device.makeDepthStencilState(descriptor:sd)
            depth = device.makeDepthStencilState(descriptor: dd)
            guard depth != nil,skyDepth != nil else { fatal("depth state"); return }
            let directory = Bundle.main.bundleURL.appendingPathComponent("NativeWorld",isDirectory:true)
            urbanEnvironment=try V11UrbanEnvironment(device:device,directory:directory)
            let stems=["world-lines","world-massing","world-static","world-scenery","world-boroughs","world-terrain","world-skyline","world-street"]
            let files=stems.flatMap{[$0+".index.json",$0+".bin"]}+["actors.index.json","sedan.bin","taxi.bin","person-mesh.bin","person-poses.bin","bike.bin","motorcycle.bin","rider-poses.bin","helicopter.bin","world-tree-sites.json","world-lamps.json","furniture.index.json","furniture-mesh.bin","furniture-poses.bin","trees.index.json","trees-mesh.bin","trees-atlas.bin","trees-placements.json"]
            for name in files {
                let url=directory.appendingPathComponent(name)
                let size=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? nil
                guard let size,size>0 else {fatal("Required offline asset missing or empty: "+name);return}
            }
            lineStore = V8LineStore(directory:directory,budget:24*1024*1024,kind:.massing)
            staticStore = V8LineStore(directory:directory,budget:32*1024*1024,kind:.staticMesh)
            sceneryStore=V8LineStore(directory:directory,budget:32*1024*1024,kind:.scenery)
            furnitureRenderer=try V9FurnitureRenderer(device:device,library:library,directory:directory,depth:view.depthStencilPixelFormat)
            streetLights=V9StreetLights(directory:directory)
            streetStore=V8LineStore(directory:directory,budget:32*1024*1024,kind:.street)
            skylineStore=V8LineStore(directory:directory,budget:16*1024*1024,kind:.skyline)
            terrainRenderer=V8TerrainRenderer(directory:directory)
            boroughRenderer=try V8BoroughRenderer(device:device,library:library,directory:directory,color:.rgba16Float,depth:view.depthStencilPixelFormat)
            treeRenderer=try V9TreeRenderer(device:device,library:library,directory:directory,depth:view.depthStencilPixelFormat)
            personRenderer=try V10PersonRenderer(device:device,library:library,directory:directory,depth:view.depthStencilPixelFormat)
            actorRenderer=try V8ActorRenderer(device:device,library:library,color:.rgba16Float,depth:view.depthStencilPixelFormat)
            actorSimulation=V12ActorSimulation(directory:directory)
            if ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test") {
                hdr?.verifyScreen(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V9_SCREEN_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("screenSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("Screen-space depth and reflection self-test failed")}
                }
                hdr?.verify(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V9_HDR_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("hdrSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("HDR tone mapping self-test failed")}
                }
                shadows?.verify(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V9_SHADOW_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("shadowSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("Directional shadow self-test failed")}
                }
                boroughRenderer?.verifyCompute(device:device,queue:q){[weak self] pass in
                    guard let self else{return}
                    self.logger.notice("V8_RUNTIME_CULL_SELFTEST session=\(self.model.journal.session,privacy:.public) pass=\(pass ? 1:0,privacy:.public)")
                    self.model.journal.record("gpuSelfTest",pass ? "pass":"fail")
                    if !pass {self.fatal("GPU culling self-test failed")}
                }
            }
            queue = q; view.delegate = self
            startSimulationCandidate()
            model.journal.transition(.streaming)
            report("Metal pipeline initialized; reading original massing pack")
            DispatchQueue.main.async{[weak model] in model?.persist()}
        } catch { fatal("pipeline \(error.localizedDescription)") }
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    private struct SimulationFrame {
        let active:V10MobilityMode
        let yaw,lookOffset:Float
        let firstPerson:Bool
        let stats:NYCWorldStats
        let drive:NYCDriveStats
        let walk:NYCWalkStats
        let ride:NYCRideStats
        let flight:NYCFlightStats
        let timeMode:V9TimeMode
        let environment:V9Environment
        let weatherUniform:SIMD4<Float>
        let weatherPhase:String
        let timestep:Double
        let actors:V12ActorPresentation
    }
    // Transitional candidate: one shared serialization lock, never two
    // simultaneous world steppers. Production activation requires parity proof.
    private let separateSimulation=ProcessInfo.processInfo.arguments.contains("--nyc-v12-simulation-candidate")
        && !ProcessInfo.processInfo.arguments.contains("--nyc-v9-facade-comparison")
        && !ProcessInfo.processInfo.arguments.contains("--nyc-v11-liberty-capture")
        && !ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test")
    private var simulationTimer:DispatchSourceTimer?
    private var simulationCadence=V12SimulationCadence()
    private var latestSimulation:SimulationFrame?
    private var simulationPressure:UInt32=0
    private func startSimulationCandidate(){
        guard separateSimulation,!libertyCapture,simulationTimer==nil else{return}
        let timer=DispatchSource.makeTimerSource(queue:DispatchQueue(label:"nyc.native.simulation.candidate",qos:.userInteractive))
        timer.schedule(deadline:.now(),repeating:.nanoseconds(16_666_667),leeway:.milliseconds(1))
        timer.setEventHandler{[weak self] in self?.candidatePulse()}
        simulationTimer=timer
        model.journal.record("simulationOwner","candidate timer; shared render lock; no GPU admission dependency")
        timer.resume()
    }
    private func candidatePulse(){
        // Never queue behind an encoder or main-thread lifecycle call.
        guard drawLock.try() else{return}
        defer{drawLock.unlock()}
        let phase=model.journal.currentPhase()
        let enabled = !simulationPaused && phase != .failed && phase != .suspended
        let now=ProcessInfo.processInfo.systemUptime
        let dt=simulationCadence.sample(now:now,active:enabled)
        guard enabled,let world else{return}
        if let batch=physicsInbox.take(epoch:model.journal.scope()){
            candidatePhysicsError=physics.reconcile(world:world,massing:batch.massing,ground:batch.ground)
        }
        let intent=model.inputSnapshot()
        let canMove=phase == .firstFrame || phase == .running
        latestSimulation=stepSimulation(world:world,now:now,dt:dt,intent:intent,canMove:canMove,
            pressureLevel:simulationPressure,facadeComparison:false)
    }
    // All mutable steps follow the same legacy order. In candidate mode only
    // the timer invokes this function; draw consumes the last copied values.
    private func stepSimulation(world:OpaquePointer,now:Double,dt:Double,intent:V10MobilityState,
        canMove:Bool,pressureLevel:UInt32,facadeComparison:Bool)->SimulationFrame? {
        var active=canMove ? intent.active:.orbit
        nyc_world_set_pressure(world,pressureLevel)
        let timestep = worldAuthority.advance(dt)
        var yaw=intent.yaw
        var lookOffset=intent.look
        let priorHeading: Double
        switch previousMode {
        case .helicopter: priorHeading=nyc_world_flight_stats(world).heading
        case .bicycle,.motorcycle: priorHeading=nyc_world_ride_stats(world).heading
        case .walk: priorHeading=nyc_world_walk_stats(world).heading
        case .sedan: priorHeading=nyc_world_drive_stats(world).heading
        case .orbit: priorHeading = -Double(yaw)
        }
        // Copied previous simulation snapshots: no GPU/worker pointers.
        let dynamic=(actorSimulation?.dynamicCircles ?? []) + (parkedSedan.map{[NYCDynamicCircle(x:Float($0.x),z:Float($0.z),radius:2.35)]} ?? [])
        let dynamicOK=dynamic.withUnsafeBufferPointer{nyc_world_set_dynamic(world,$0.baseAddress,UInt32($0.count))}
        if dynamicOK==0 {fatal("Invalid dynamic actor snapshot");return nil}
        var transitionHeading=priorHeading
        if canMove,let target=intent.pending {
            let pos=nyc_world_stats(world)
            let f=nyc_world_flight_stats(world)
            let speed=active == .sedan ? nyc_world_drive_stats(world).speed : nyc_world_ride_stats(world).speed
            let clearance=nyc_world_probe_spawn(world,target == .helicopter ? 1:0,target == .walk ? 0.35:target == .bicycle || target == .motorcycle ? 0.65:1.05)
            var decision=V10TransitionDecision.evaluate(from:active,to:target,altitude:f.altitude,verticalSpeed:f.verticalSpeed,speed:speed,clearance:clearance)
            var transfer:(x:Double,z:Double,radius:Double)?
            var nextParked=parkedSedan
            func result(_ value:UInt32)->V10TransitionDecision {
                value==0 ? .accept:value==1 ? .wait:.reject("No clear transfer path")
            }
            func vacant(_ x:Double,_ z:Double,_ radius:Double)->Bool {
                !(actorSimulation?.dynamicCircles ?? []).contains{hypot(x-Double($0.x),z-Double($0.z))<radius+Double($0.radius)}
            }
            if decision == .accept && active == .sedan && target == .walk {
                let d=nyc_world_drive_stats(world)
                if d.ready==0 {decision = .wait}
                else {
                    // Side exit, not a spawn at an unrelated location.
                    let choices=[1.0,-1.0].map{side in (x:pos.x+cos(priorHeading)*side*2.8,z:pos.z+sin(priorHeading)*side*2.8,radius:0.3)}
                    var pending=false
                    for p in choices {
                        let status=nyc_world_local_transfer(world,p.x,p.z,p.radius,0)
                        if status==1{pending=true}
                        if status==0 && vacant(p.x,p.z,p.radius){transfer=p;break}
                    }
                    if transfer != nil {nextParked = .init(x:pos.x,z:pos.z,y:d.groundY,heading:priorHeading)}
                    else {decision=pending ? .wait:.reject("No clear exit beside car")}
                }
            } else if target == .sedan, let parked=parkedSedan, decision == .accept {
                if hypot(parked.x-pos.x,parked.z-pos.z)>4 {decision = .reject("Return to parked car (within 4 m)")}
                else {
                    decision=result(nyc_world_local_transfer(world,parked.x,parked.z,1.05,0))
                    if decision == .accept && !vacant(parked.x,parked.z,1.05){decision = .reject("Car entry obstructed")}
                    if decision == .accept {transfer=(parked.x,parked.z,1.05);transitionHeading=parked.heading;nextParked=nil}
                }
            }
            if model.resolveMode(target,generation:intent.generation,decision:decision,heading:transitionHeading) {
                if let p=transfer {
                    // Serialized world access: no mutation between probe and commit.
                    guard nyc_world_local_transfer(world,p.x,p.z,p.radius,1)==0 else{fatal("Transfer commit mismatch");return nil}
                }
                parkedSedan=nextParked
                let updatedDynamic=(actorSimulation?.dynamicCircles ?? []) + (parkedSedan.map{[NYCDynamicCircle(x:Float($0.x),z:Float($0.z),radius:2.35)]} ?? [])
                _ = updatedDynamic.withUnsafeBufferPointer{nyc_world_set_dynamic(world,$0.baseAddress,UInt32($0.count))}
                active=target; yaw = -Float(transitionHeading); lookOffset=0
                model.journal.record("mobility","\(previousMode.rawValue) -> \(target.rawValue) at \(pos.x),\(pos.z)")
            }
        }
        let input=canMove && intent.pending == nil ? intent.input : SIMD2<Double>.zero
        let c=Double(cos(yaw)),s=Double(sin(yaw))
        switch active {
        case .sedan:
            if previousMode != active { nyc_world_reset_drive(world,transitionHeading) }
            nyc_world_drive_step(world,input.x,-input.y,timestep)
        case .walk:
            if previousMode != active { nyc_world_reset_walk(world,transitionHeading) }
            nyc_world_walk_step(world,input.x*c+input.y*s,-input.x*s+input.y*c,timestep)
        case .helicopter:
            if previousMode != active { nyc_world_reset_flight(world,priorHeading) }
            nyc_world_flight_step(world,input.x,-input.y,intent.pending == nil ? intent.lift:0,timestep)
        case .bicycle,.motorcycle:
            if previousMode != active { nyc_world_reset_ride(world,priorHeading) }
            nyc_world_ride_step(world,input.x,-input.y,active == .motorcycle ? 1:0,timestep)
        case .orbit:
            nyc_world_step(world,input.x*c+input.y*s,-input.x*s+input.y*c,timestep)
        }
        previousMode=active
        let flight=nyc_world_flight_stats(world)
        let ride=nyc_world_ride_stats(world)
        let walk=nyc_world_walk_stats(world)
        let drive=nyc_world_drive_stats(world)
        let stats = nyc_world_stats(world)
        // The actor simulation owns its mutable state during this step.
        // Density changes govern new admissions; do not delete nearby actors.
        // Sample one environment snapshot before all dependent simulation/rendering.
        let selection=model.environmentSelection()
        let timeMode=facadeComparison ? V9TimeMode.golden:selection.0
        if timeMode != previousTimeMode {cycleElapsed=0;previousTimeMode=timeMode}
        if timeMode == .cycle {cycleElapsed+=timestep}
        if !facadeComparison {weather.advance(dt:timestep,mode:selection.1)}
        let baseline=timeMode.sample(elapsed:cycleElapsed)
        let environment=facadeComparison ? baseline:weather.apply(to:baseline)
        let weatherUniform:SIMD4<Float> = facadeComparison ? .zero:weather.shader
        let weatherPhase=facadeComparison ? "diagnostic-clear":weather.current.rawValue
        let trafficNight=environment.state.w
        let trafficTarget=UInt32(pressureLevel>=2 ? 24:pressureLevel==1 ? 36:trafficNight>0.65 ? 32:48)
        let observations=actorSimulation?.advance(stats:stats,dt:facadeComparison ? 0:timestep,target:trafficTarget,pedestrianTarget:pressureLevel>=2 ? 32:pressureLevel==1 ? 48:trafficNight>0.65 ? 40:96,playerRadius:active == .orbit || active == .helicopter ? 0:active == .walk ? 0.35:1.2) ?? []
        let parkedObservations=parkedSedan.map{[V12EntityObservation(key:.init(kind:.parkedVehicle,id:1),x:$0.x,z:$0.z)]} ?? []
        let revision=actorSimulation?.revision ?? 0
        let observer=SIMD2(stats.x,stats.z)
        let displaced=authorityObserver.map{hypot($0.x-stats.x,$0.y-stats.z)>=8} ?? true
        if actorRevision != revision || authorityParked != parkedSedan || displaced {
            worldAuthority.reconcile(observations+parkedObservations,observerX:stats.x,observerZ:stats.z)
            actorRevision=revision;authorityParked=parkedSedan;authorityObserver=observer
        }
        if now-lastWorldLog>=1 {
            lastWorldLog=now
            let snapshot=worldAuthority.snapshot
            if let a=actorSimulation {
                let p=a.pedestrianMetrics
                let work=a.pedestrianWork
                model.journal.record("entityBudget","simMS=\(a.simulationMS) peakMS=\(a.peakSimulationMS) reusedFrames=\(a.skippedFrames) near=\(work.near) far=\(work.far) neighborChecks=\(work.checks) routeRebuilds=\(work.rebuilds) routeChecks=\(work.candidates)")
                model.journal.record("pedestrianSimulation","active=\(a.pedestrianPoses.count) spawned=\(p.spawned) retired=\(p.retired) transitions=\(p.transitions)")
            }
            if let t=actorSimulation?.trafficStats {
                model.journal.record("trafficSimulation","tick=\(t.tick) active=\(t.active) target=\(t.target) signals=\(t.signalizedLanes) waiting=\(t.waiting) redWait=\(t.redWaitTicks) congestionChoices=\(t.congestionChoices) spawned=\(t.spawned) retired=\(t.retired)")
            }
            model.journal.record("worldSimulation","tick=\(snapshot.tick) actors=\(snapshot.entities.count) cells=\(snapshot.cells.count) admissions=\(worldAuthority.admitted) retirements=\(worldAuthority.retired) rejected=\(worldAuthority.rejectedSnapshots) discarded=\(worldAuthority.clock.discardedSeconds)")
        }
        return .init(active:active,yaw:yaw,lookOffset:lookOffset,firstPerson:intent.firstPerson,
            stats:stats,drive:drive,walk:walk,ride:ride,flight:flight,timeMode:timeMode,
            environment:environment,weatherUniform:weatherUniform,weatherPhase:weatherPhase,timestep:timestep,actors:actorSimulation?.presentation ?? .empty)
    }

    func draw(in view: MTKView) {
        drawLock.lock(); defer { drawLock.unlock() }
        let phase=model.journal.currentPhase()
        let frameEpoch=model.journal.scope()
        guard !simulationPaused && phase != .failed && phase != .suspended else{return}
        guard let world, let queue, let geoPipeline, let staticPipeline, let attributePipeline, let materialPipeline, let harborPipeline, let urbanEnvironment, let depth, let lineStore, let staticStore, let sceneryStore, let skylineStore, let streetStore, let device = view.device,
              view.drawableSize.width>0,view.drawableSize.height>0 else { return }
        guard frames.wait(timeout:.now()) == .success else {model.frameGovernor.skip();return}
        var submitted = false
        defer { if !submitted { frames.signal() } }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        let dt = lastTime.map { now-$0 } ?? 0
        lastTime = now
        let (intent, trim) = model.takeInput()
        let facadeComparison=libertyCapture || ProcessInfo.processInfo.arguments.contains("--nyc-v9-facade-comparison")
        let canMove = !facadeComparison && (phase == .firstFrame || phase == .running)
        let thermal=ProcessInfo.processInfo.thermalState.rawValue
        if now-memorySampleTime>=1 {
            memorySampleTime=now
            memoryHeadroom=UInt64(os_proc_available_memory())
        }
        let lowHeadroom=memoryHeadroom>0 && memoryHeadroom<128*1024*1024
        let pressureLevel=pressure.update(now:now,memoryWarning:trim || lowHeadroom,thermal:thermal)
        let candidate=memoryPolicy.update(now:now,headroom:memoryHeadroom,physical:ProcessInfo.processInfo.physicalMemory,pressure:pressureLevel,allowExpansion:cacheProfile != .standard && !facadeComparison)
        if candidate != expandedCache {
            expandedCache=candidate
            func mib(_ low:Int,_ high:Int)->Int{(candidate ? high:low)*1024*1024}
            let slots=candidate ? 6:4
            lineStore.setBudget(mib(24,40),admissions:slots)
            staticStore.setBudget(mib(32,48),admissions:slots)
            sceneryStore.setBudget(mib(32,48),admissions:slots)
            streetStore.setBudget(mib(32,48),admissions:slots)
            skylineStore.setBudget(mib(16,24),admissions:slots)
            model.journal.record("cacheBudget",candidate ? "expanded 208 MiB":"standard 136 MiB")
        }
        let canPromote=canMove && !ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test") && thermal<2 && pressureLevel==0
        let requestedFPS=canPromote ? model.frameGovernor.snapshot().targetFPS:30
        if view.preferredFramesPerSecond != requestedFPS {view.preferredFramesPerSecond=requestedFPS}
        let trimmed=pressureLevel>=2
        simulationPressure=pressureLevel
        let frame:SimulationFrame?
        if separateSimulation && !libertyCapture {
            frame=latestSimulation
        }else{
            frame=stepSimulation(world:world,now:now,dt:dt,intent:intent,canMove:canMove,
                pressureLevel:pressureLevel,facadeComparison:facadeComparison)
        }
        guard let frame else{return}
        if let meshes=actorSimulation?.takeMeshes(){actorRenderer?.install(meshes)}
        let active=frame.active,yaw=frame.yaw,lookOffset=frame.lookOffset
        let driving=active == .sedan,walking=active == .walk
        let riding=active == .bicycle || active == .motorcycle,flying=active == .helicopter
        let rideMode=active.rideCode
        let stats=frame.stats,drive=frame.drive,walk=frame.walk,ride=frame.ride,flight=frame.flight
        let timeMode=frame.timeMode,weatherUniform=frame.weatherUniform,weatherPhase=frame.weatherPhase
        var environment=frame.environment
        // Camera interpolation/ambient control use render elapsed, not a
        // repeated copy of the last simulation quantum.
        let timestep=separateSimulation && !libertyCapture ? max(0,min(dt,0.1)):frame.timestep
        var tiles = [NYCTile](repeating:NYCTile(),count:Int(NYC_TILE_CAPACITY))
        let count = tiles.withUnsafeMutableBufferPointer {
            Int(nyc_world_copy_tiles(world,$0.baseAddress,UInt32($0.count)))
        }
        let demands = tiles.prefix(count).map {
            V8LineStore.Demand(id:V8CellID(x:$0.x,z:$0.z),priority:$0.state)
        }
        let massDemands=V9VisualCoverage.demands(near:demands,x:stats.x,z:stats.z,radius:flying ? (expandedCache ? 12:10):(expandedCache ? 10:9),pressure:pressureLevel)
        let groundDemands=V9VisualCoverage.demands(near:demands,x:stats.x,z:stats.z,radius:flying ? (expandedCache ? 10:8):(expandedCache ? 9:7),pressure:pressureLevel)
        let snapshot = lineStore.reconcile(massDemands,trim:trimmed)
        let staticSnapshot = staticStore.reconcile(groundDemands,trim:trimmed)
        let scenery=sceneryStore.reconcile(groundDemands,trim:trimmed)
        let skyline=skylineStore.reconcile(V9VisualCoverage.skyline(x:stats.x,z:stats.z,pressure:pressureLevel),trim:trimmed)
        let skylineVisible=Set(skyline.chunks.map(\.id))
        let street=streetStore.reconcile(V9VisualCoverage.demands(near:demands,x:stats.x,z:stats.z,radius:expandedCache ? 6:4,pressure:pressureLevel),trim:trimmed)
        let streetIDs=Set(street.chunks.map(\.id))
        streetBuffers=streetBuffers.filter{streetIDs.contains($0.key)}
        let physicalIDs=Set(demands.filter{$0.priority<=2}.map(\.id))
        let physicalMass=snapshot.chunks.filter{physicalIDs.contains($0.id)}
        let physicalGround=staticSnapshot.chunks.filter{physicalIDs.contains($0.id)}
        let sceneryIDs=Set(scenery.chunks.map(\.id))
        sceneryBuffers=sceneryBuffers.filter{sceneryIDs.contains($0.key)}
        sceneryAttributeBuffers=sceneryAttributeBuffers.filter{sceneryIDs.contains($0.key)}
        sceneryMaterials.retain(sceneryIDs)
        let physicsError:String?
        if separateSimulation && !libertyCapture {
            let demand=V12PhysicsDemand(epoch:frameEpoch,massing:physicalMass,ground:physicalGround)
            physicsError=physicsInbox.offer(demand) ? candidatePhysicsError:"Candidate physics demand rejected"
        }else{
            physicsError=physics.reconcile(world:world,massing:physicalMass,ground:physicalGround)
        }
        let readyActorCells=Set(physicalMass.map(\.id)).intersection(Set(physicalGround.map(\.id))).intersection(physics.installed)
        let staticVisible = Set(staticSnapshot.chunks.map(\.id))
        staticBuffers = staticBuffers.filter{staticVisible.contains($0.key)}
        staticAttributeBuffers=staticAttributeBuffers.filter{staticVisible.contains($0.key)}
        staticMaterials.retain(staticVisible)
        let visible = Set(snapshot.chunks.map(\.id))
        var allocationError = false
        for chunk in street.chunks where !chunk.vertices.isEmpty && streetBuffers[chunk.id]==nil {
            streetBuffers[chunk.id]=chunk.vertices.withUnsafeBufferPointer{ptr in
                guard let p=ptr.baseAddress else{return nil}
                return device.makeBuffer(bytes:p,length:chunk.bytes,options:.storageModeShared)
            }
            if streetBuffers[chunk.id]==nil {allocationError=true}
        }
        for chunk in staticSnapshot.chunks where !chunk.vertices.isEmpty && staticBuffers[chunk.id] == nil {
            let buffer = chunk.vertices.withUnsafeBufferPointer { ptr -> MTLBuffer? in
                guard let base = ptr.baseAddress else { return nil }
                return device.makeBuffer(bytes:base,length:chunk.bytes,options:.storageModeShared)
            }
            if let buffer { staticBuffers[chunk.id]=buffer } else { allocationError=true }
        }
        for chunk in scenery.chunks where !chunk.vertices.isEmpty && sceneryBuffers[chunk.id]==nil {
            let buffer=chunk.vertices.withUnsafeBufferPointer { ptr -> MTLBuffer? in
                guard let p=ptr.baseAddress else {return nil}
                return device.makeBuffer(bytes:p,length:chunk.bytes,options:.storageModeShared)
            }
            if let buffer {sceneryBuffers[chunk.id]=buffer}else{allocationError=true}
        }
        // Attribute sidecars are immutable and evicted with their geometry.
        for chunk in staticSnapshot.chunks where !chunk.attributes.isEmpty && staticAttributeBuffers[chunk.id]==nil {
            staticAttributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                guard let base=raw.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
            }
            if staticAttributeBuffers[chunk.id]==nil{allocationError=true}
        }
        for chunk in scenery.chunks where !chunk.attributes.isEmpty && sceneryAttributeBuffers[chunk.id]==nil {
            sceneryAttributeBuffers[chunk.id]=chunk.attributes.withUnsafeBytes{ (raw:UnsafeRawBufferPointer) in
                guard let base=raw.baseAddress else{return nil}
                return device.makeBuffer(bytes:base,length:raw.count,options:.storageModeShared)
            }
            if sceneryAttributeBuffers[chunk.id]==nil{allocationError=true}
        }
        // Cross-cell instances share stable IDs. Draw once, even when several
        // intersecting cells are resident. Geometry is immutable in this pack.
        let nearChanged=visible != lastVisible
        if nearChanged {
            var seen = Set<UInt32>()
            var instances = [SIMD4<Float>]()
            for chunk in snapshot.chunks {
                for i in stride(from:0,to:chunk.vertices.count,by:3) {
                    let id = UInt32(chunk.vertices[i+2].x)
                    if seen.insert(id).inserted { instances.append(contentsOf:chunk.vertices[i..<i+3]) }
                }
            }
            nearIDs=seen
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
        if nearChanged || skylineVisible != lastSkylineVisible {
            var seen=nearIDs,far=[SIMD4<Float>]()
            for chunk in skyline.chunks {
                for i in stride(from:0,to:chunk.vertices.count,by:3) {
                    let id=UInt32(chunk.vertices[i+2].x)
                    if seen.insert(id).inserted {far.append(contentsOf:chunk.vertices[i..<i+3])}
                }
            }
            if far.isEmpty {skylineBuffer=nil;skylineCount=0;lastSkylineVisible=skylineVisible}
            else {
                let next=far.withUnsafeBufferPointer{ptr -> MTLBuffer? in
                    guard let base=ptr.baseAddress else{return nil}
                    return device.makeBuffer(bytes:base,length:ptr.count*16,options:.storageModeShared)
                }
                if let next {skylineBuffer=next;skylineCount=far.count/3;lastSkylineVisible=skylineVisible}
                else {skylineBuffer=nil;skylineCount=0;lastSkylineVisible.removeAll();allocationError=true}
            }
        }
        let aspect = Float(max(1,view.drawableSize.width)/max(1,view.drawableSize.height))
        let targetYaw=flying ? -Float(flight.heading)+lookOffset : riding ? -Float(ride.heading)+lookOffset : driving ? -Float(drive.heading)+lookOffset : yaw
        let firstPerson=active != .orbit && frame.firstPerson
        let renderedYaw=cameraRig.sampleYaw(mode:active,targetYaw:targetYaw,dt:timestep)
        var params=SIMD4<Float>(Float(stats.x),Float(stats.z),aspect,renderedYaw)
        var cameraDistance=active.chaseDistance
        if (driving && drive.ready != 0) || (walking && walk.ready != 0) || (riding && ride.ready != 0) {
            for distance in stride(from:walking || riding ? 2.0:3.0,through:Double(cameraDistance),by:0.5) {
                let p=nyc_world_probe_drive(world,stats.x+Double(sin(params.w))*distance,stats.z+Double(cos(params.w))*distance)
                if p.blocked==UInt32(NYC_DRIVE_COLLISION) {cameraDistance=Float(max(walking || riding ? 1.5:2.5,distance-0.5));break}
            }
        }
        let chaseDistance=cameraRig.sampleDistance(limit:cameraDistance,dt:timestep)
        cameraDistance=firstPerson ? -active.eyeHeight:chaseDistance
        var cameraMode=SIMD4<Float>(flying ? 3:walking || riding ? 2:driving ? 1:0,Float(flying ? flight.altitude:riding ? ride.groundY:walking ? walk.groundY:drive.groundY),cameraDistance,ProcessInfo.processInfo.arguments.contains("--nyc-v8-legacy-facade") ? 1:0)
        if libertyCapture {
            params.w=1.291
            cameraMode=SIMD4<Float>(3,45,115,cameraMode.w)
        }
        // The camera-relative listener and traffic snapshots are sampled at 10 Hz.
        let enableAudio=canMove && model.wantsSound() && !ProcessInfo.processInfo.arguments.contains("--nyc-v8-gpu-test")
        audio.setActive(enableAudio)
        if enableAudio {
            audioElapsed+=timestep
            if audioElapsed>=0.1-1e-10 {
                audioElapsed=max(0,audioElapsed-0.1)
                let angle=Double(params.w),d=Double(cameraMode.z)
                let offset=active == .orbit ? 110:d<0 ? 0:max(active == .sedan ? 2.5:1.5,d)
                let eyeY=active == .orbit ? 75:Double(cameraMode.y)+(d<0 ? -d:active == .sedan ? max(2.8,offset*0.5):max(1.8,offset*0.4))
                let playerSpeed=flying ? abs(flight.speed):riding ? ride.speed:walking ? walk.speed:abs(drive.speed)
                let kind=flying ? 2:active == .sedan || active == .motorcycle ? 1:0
                audio.submit(audioMixer.sample(sources:frame.actors.audioSources,
                    x:stats.x+sin(angle)*offset,y:eyeY,z:stats.z+cos(angle)*offset,yaw:angle,
                    playerSpeed:playerSpeed,playerKind:kind,walking:walking,walkDistance:walk.distance,
                    rain:Double(weatherUniform.y),pressure:pressureLevel))
            }
        }else{audioMixer.reset();audioElapsed=0}
        guard let hdr,let scene=hdr.acquire(device:device,width:drawable.texture.width,height:drawable.texture.height) else {
            fatal("HDR scene allocation failed");return
        }
        defer {if !submitted {hdr.release(scene)}}
        pass.colorAttachments[0].texture=scene.texture
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture=scene.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth=1
        let boroughDraw=boroughRenderer?.prepare(device:device,command:command,params:params,mode:cameraMode,pressure:pressureLevel,frameSlot:scene.slot)
        guard let shadow=shadows?.encode(device:device,command:command,params:params,buildings:massBuffer,count:massCount,
            staticChunks:staticSnapshot.chunks,staticBuffers:staticBuffers,sceneryChunks:scenery.chunks,sceneryBuffers:sceneryBuffers,
            legacy:cameraMode.w>0.5,environment:environment,frameSlot:scene.slot) else {fatal("Shadow depth target allocation or encoding failed");return}
        guard let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { return }
        encoder.setFragmentTexture(shadow,index:0)
        encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        encoder.setFragmentTexture(urbanEnvironment.landUse,index:1)
        var urban=SIMD4<Float>(facadeComparison ? 0:Float(worldAuthority.clock.seconds.truncatingRemainder(dividingBy:86400)),urbanEnvironment.available ? 1:0,weatherUniform.z,weatherUniform.y)
        encoder.setFragmentBytes(&urban,length:16,index:9)
        let lamps=streetLights?.sample(params:params,mode:cameraMode,environment:environment,pressure:pressureLevel) ?? Array(repeating:SIMD4<Float>.zero,count:36)
        lamps.withUnsafeBufferPointer{ptr in
            if let p=ptr.baseAddress {encoder.setFragmentBytes(p,length:ptr.count*16,index:7)}
        }
        let lampCount=streetLights?.count ?? 0
        encoder.setVertexBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        if cameraMode.w < 0.5,let skyPipeline,let skyDepth {
            encoder.setDepthStencilState(skyDepth)
            encoder.setRenderPipelineState(skyPipeline)
            encoder.setFragmentBytes(&params,length:16,index:1)
            encoder.setFragmentBytes(&cameraMode,length:16,index:3)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        }
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(geoPipeline)
        encoder.setVertexBytes(&cameraMode,length:MemoryLayout<SIMD4<Float>>.stride,index:3)
        let count3D = massCount+skylineCount
        if let buffer = massBuffer, massCount > 0 {
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:massCount)
        }
        if let buffer=skylineBuffer,skylineCount>0 {
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:16,index:1)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:36,instanceCount:skylineCount)
        }
        if let boroughDraw {boroughRenderer?.draw(boroughDraw,encoder:encoder,params:params,mode:cameraMode)}
        let boroughCount=boroughDraw?.candidates ?? 0
        let actors=actorRenderer?.draw(device:device,encoder:encoder,stats:stats,drive:drive,driving:driving && !firstPerson,parked:facadeComparison ? nil:parkedSedan,presentation:frame.actors,
            ready:readyActorCells,params:params,mode:cameraMode) ?? 0
        // Restore shared environment/texture bindings after other renderers.
        encoder.setFragmentTexture(shadow,index:0)
        encoder.setFragmentTexture(urbanEnvironment.landUse,index:1)
        encoder.setFragmentBytes(&environment,length:MemoryLayout<V9Environment>.stride,index:6)
        encoder.setFragmentBytes(&urban,length:16,index:9)
        lamps.withUnsafeBufferPointer{ptr in
            if let p=ptr.baseAddress{encoder.setFragmentBytes(p,length:ptr.count*16,index:7)}
        }
        // Restore shared camera buffers after actor bindings.
        encoder.setVertexBytes(&cameraMode,length:16,index:3)
        encoder.setRenderPipelineState(staticPipeline)
        var staticTriangles = 0
        for chunk in staticSnapshot.chunks {
            guard let buffer=staticBuffers[chunk.id] else { continue }
            if !chunk.attributes.isEmpty {
                guard let attributes=staticAttributeBuffers[chunk.id] else{continue}
                if !chunk.materialIDs.isEmpty {
                    guard staticMaterials.bind(chunk,device:device,encoder:encoder) else{allocationError=true;continue}
                    encoder.setRenderPipelineState(materialPipeline)
                }else{encoder.setRenderPipelineState(attributePipeline)}
                encoder.setVertexBuffer(attributes,offset:0,index:4)
            }else{encoder.setRenderPipelineState(staticPipeline)}
            var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
            encoder.setVertexBytes(&origin,length:MemoryLayout<SIMD2<Float>>.stride,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count)
            staticTriangles += chunk.vertices.count/3
        }
        var sceneryTriangles=0
        for chunk in scenery.chunks {
            guard let buffer=sceneryBuffers[chunk.id] else {continue}
            if !chunk.attributes.isEmpty {
                guard let attributes=sceneryAttributeBuffers[chunk.id] else{continue}
                if !chunk.materialIDs.isEmpty {
                    guard sceneryMaterials.bind(chunk,device:device,encoder:encoder) else{allocationError=true;continue}
                    encoder.setRenderPipelineState(materialPipeline)
                }else{encoder.setRenderPipelineState(attributePipeline)}
                encoder.setVertexBuffer(attributes,offset:0,index:4)
            }else{encoder.setRenderPipelineState(staticPipeline)}
            var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:16,index:1)
            encoder.setVertexBytes(&origin,length:8,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count)
            sceneryTriangles += chunk.vertices.count/3
        }
        encoder.setRenderPipelineState(staticPipeline)
        var streetTriangles=0
        for chunk in street.chunks {
            guard let buffer=streetBuffers[chunk.id] else{continue}
            var origin=SIMD2<Float>(Float(chunk.id.x)*64,Float(chunk.id.z)*64)
            encoder.setVertexBuffer(buffer,offset:0,index:0)
            encoder.setVertexBytes(&params,length:16,index:1)
            encoder.setVertexBytes(&origin,length:8,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:chunk.vertices.count)
            streetTriangles += chunk.vertices.count/3
        }
        let terrainTriangles=terrainRenderer?.draw(device:device,encoder:encoder,params:params,mode:cameraMode,pressure:pressureLevel,staticPipeline:staticPipeline,attributePipeline:attributePipeline,materialPipeline:materialPipeline) ?? 0
        encoder.setRenderPipelineState(staticPipeline)
        // Original harbor plane at y=-2.2; draw only observer-local portion.
        // Source-scale analytic waves; no shoreline geometry or physics change.
        encoder.setRenderPipelineState(harborPipeline)
        let loX=max(-30000.0,stats.x-1200),hiX=min(30000.0,stats.x+1200)
        let loZ=max(-30050.0,stats.z-1200),hiZ=min(29950.0,stats.z+1200)
        if loX<hiX && loZ<hiZ {
            let a=Float(loX-stats.x),b=Float(hiX-stats.x),c=Float(loZ-stats.z),e=Float(hiZ-stats.z),rgb=Float(0x355a70)
            let sea=[SIMD4<Float>(a,-2.2,c,rgb),SIMD4<Float>(a,-2.2,e,rgb),SIMD4<Float>(b,-2.2,c,rgb),
                     SIMD4<Float>(b,-2.2,c,rgb),SIMD4<Float>(a,-2.2,e,rgb),SIMD4<Float>(b,-2.2,e,rgb)]
            var origin=SIMD2<Float>(Float(stats.x),Float(stats.z))
            encoder.setVertexBytes(&params,length:16,index:1)
            encoder.setVertexBytes(&origin,length:8,index:2)
            sea.withUnsafeBufferPointer{ptr in
                if let p=ptr.baseAddress {
                    encoder.setVertexBytes(p,length:ptr.count*16,index:0)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6)
                }
            }
        }
        encoder.setRenderPipelineState(staticPipeline)
        let furnitureTriangles=furnitureRenderer?.draw(encoder:encoder,params:params,mode:cameraMode,pressure:pressureLevel) ?? 0
        let furnitureInstances=furnitureRenderer?.instanceCount ?? 0
        streetTriangles+=furnitureTriangles
        let trees=treeRenderer?.draw(device:device,encoder:encoder,params:params,mode:cameraMode,time:facadeComparison ? 0:Float(worldAuthority.clock.seconds.truncatingRemainder(dividingBy:3600)),pressure:pressureLevel) ?? 0
        let treeTriangles=treeRenderer?.triangleCount ?? 0
        let taxiCount=actorRenderer?.taxiCount ?? 0
        let brakeCount=actorRenderer?.brakeCount ?? 0
        let personTriangles=personRenderer?.draw(encoder:encoder,params:params,mode:cameraMode,walk:walk,visible:walking && walk.ready != 0 && !firstPerson,dt:timestep) ?? 0
        // The captured Manhattan sidewalk tracks are ground-level. Only
        // draw in resident physics cells, using the same original person mesh.
        let pedestrianTriangles=personRenderer?.drawCrowd(encoder:encoder,params:params,mode:cameraMode,
            poses:facadeComparison ? []:frame.actors.pedestrians,ready:readyActorCells) ?? 0
        streetTriangles+=pedestrianTriangles
        let rideTriangles=personRenderer?.drawRide(encoder:encoder,params:params,mode:cameraMode,ride:ride,motor:rideMode==2,visible:riding && ride.ready != 0 && !firstPerson) ?? 0
        let heliTriangles=personRenderer?.drawFlight(encoder:encoder,params:params,mode:cameraMode,flight:flight,visible:flying && !firstPerson) ?? 0
        encoder.endEncoding()
        guard hdr.composite(command:command,scene:scene.texture,depth:scene.depth,drawable:drawable.texture,legacy:cameraMode.w>0.5,params:params,mode:cameraMode,pressure:pressureLevel,weather:weatherUniform) else {fatal("HDR composite encoding failed");return}
        let shouldReport = now-lastReport >= 0.25
        if shouldReport {
            lastReport = now
            let speed=Int((flying ? abs(flight.speed):riding ? ride.speed:walking ? walk.speed:abs(drive.speed))*3.6)
            let pose=V10MapPose(x:stats.x,z:stats.z,heading:flying ? flight.heading:riding ? ride.heading:walking ? walk.heading:driving ? drive.heading : -Double(yaw))
            DispatchQueue.main.async { [weak model] in model?.speedKPH=speed;model?.mapPose=pose;model?.altitude=flying ? Int(flight.altitude.rounded(.up)):0;model?.flightVertical=flying ? flight.verticalSpeed:0;model?.flightStatus=flight.blocked==0 ? "Clear":flight.blocked==1 ? "Streaming…":flight.blocked==2 ? "Clearance blocked":"No landing surface" }
        }
        let errors:[String?]=[snapshot.error,staticSnapshot.error,scenery.error,skyline.error,street.error,
            boroughRenderer?.error,terrainRenderer?.error,physicsError,actorSimulation?.error,actorRenderer?.error,personRenderer?.error,treeRenderer?.error,streetLights?.error,furnitureRenderer?.error,
            allocationError ? "Metal buffer allocation failed" : nil]
        let issue=errors.compactMap{$0}.first
        let openingErrors=[snapshot.openFailure,staticSnapshot.openFailure,scenery.openFailure,skyline.openFailure,street.openFailure,boroughRenderer?.openFailure,terrainRenderer?.openFailure]
        if let openingError=openingErrors.compactMap({$0}).first {fatal(openingError)}
        let resourcesReady=(!separateSimulation || Set(physicalMass.map(\.id)).intersection(Set(physicalGround.map(\.id))).isSubset(of:physics.installed)) && snapshot.activeReady && staticSnapshot.activeReady && scenery.opened && skyline.opened && street.activeReady &&
            boroughRenderer?.opened == true && terrainRenderer?.opened == true && actorRenderer?.ready == true && personRenderer?.ready == true && treeRenderer?.ready == true && streetLights?.ready == true && furnitureRenderer?.ready == true
        let drivingStatus = ["clear","waiting for cells","building collision","no ground"]
        let motion = driving ? " / \(Int(abs(drive.speed)*3.6)) km/h / \(drivingStatus[min(Int(drive.blocked),3)])" : ""
        let detail = "visual cells \(snapshot.chunks.count)/\(massDemands.filter{$0.priority<=2}.count) / physics cells \(physicalIDs.count) / skyline \(skylineCount) / instances \(count3D) / triangles \(staticTriangles) / borough candidates \(boroughCount) / street \(streetTriangles) / scenery \(sceneryTriangles) / terrain \(terrainTriangles) / trees \(trees) / taxis \(taxiCount) / actors \(actors) / I/O \(snapshot.pending+staticSnapshot.pending+scenery.pending)" + motion
        let message = issue.map { "FAIL: \($0)" } ?? ((!resourcesReady ? "Preparing required resources / " : count3D > 0 ? "GPU submitted original massing / " : "No original massing yet / ") + detail)
        let cpuMS=(CACurrentMediaTime()-now)*1000
        let nearCPU=snapshot.bytes+staticSnapshot.bytes+scenery.bytes+skyline.bytes+street.bytes
        let coarseCPU=(boroughRenderer?.cpuBytes ?? 0)+(terrainRenderer?.cpuBytes ?? 0)+(treeRenderer?.cpuBytes ?? 0)
        let cpuBytes=nearCPU+coarseCPU
        let staticGPU=staticBuffers.values.reduce(0){$0+$1.length}+staticAttributeBuffers.values.reduce(0){$0+$1.length}+staticMaterials.bytes
        let sceneryGPU=sceneryBuffers.values.reduce(0){$0+$1.length}+sceneryAttributeBuffers.values.reduce(0){$0+$1.length}+sceneryMaterials.bytes
        let streetGPU=streetBuffers.values.reduce(0){$0+$1.length}
        let massGPU=(massBuffer?.length ?? 0)+(skylineBuffer?.length ?? 0)
        let nearGPU=massGPU+staticGPU+sceneryGPU+streetGPU+urbanEnvironment.bytes
        let terrainGPU=(boroughRenderer?.gpuBytes ?? 0)+(terrainRenderer?.gpuBytes ?? 0)
        let actorGPU=(treeRenderer?.gpuBytes ?? 0)+(actorRenderer?.gpuBytes ?? 0)+(furnitureRenderer?.gpuBytes ?? 0)
        let coarseGPU=terrainGPU+actorGPU+(personRenderer?.gpuBytes ?? 0)
        let hdrBytes=hdr.allocatedBytes()
        let gpuBytes=nearGPU+coarseGPU+(shadows?.allocatedBytes ?? 0)+hdrBytes
        let metalAllocated=Int(device.currentAllocatedSize)
        let headroom=memoryHeadroom
        let cacheLimit=expandedCache ? 208:136
        let logMetrics=now-lastMetricLog>=1
        if logMetrics {lastMetricLog=now}
        let nearIO=snapshot.pending+staticSnapshot.pending+scenery.pending+skyline.pending+street.pending
        let coarseIO=(boroughRenderer?.pending ?? 0)+(terrainRenderer?.pending ?? 0)
        let additionalIO=(treeRenderer?.pending ?? 0)+(furnitureRenderer?.pending ?? 0)
        let captureIO=nearIO+coarseIO+additionalIO
        let captureLegacy=Int(cameraMode.w)
        let libertyTriangles=terrainRenderer?.libertyTriangles ?? 0
        let libertyPending=terrainRenderer?.pending ?? -1
        let libertyReady=libertyCapture && terrainRenderer?.opened == true && libertyTriangles>1806 && libertyPending==0 && pressureLevel==0
        let captureYaw=params.w
        let savedObserver=V8ObserverCheckpoint(x:stats.x,z:stats.z,yaw:Double(params.w),parked:parkedSedan)
        let completedStatic = staticTriangles
        let hasLines = count3D > 0
        let semaphore = frames
        guard let receipt=model.journal.beginGPUFrame(epoch:frameEpoch) else{return}
        let journal=model.journal
        command.addCompletedHandler { [weak self] cb in
            defer { hdr.release(scene);semaphore.signal() }
            let accepted=journal.finishGPUFrame(receipt)
            guard accepted,let self else{return}
            if cb.status != .completed {
                let detail="GPU \(cb.error?.localizedDescription ?? "command error")"
                if journal.scopedFailure(detail,epoch:frameEpoch){
                    self.audio.setActive(false)
                    self.logger.error("V8_RUNTIME_FAILURE session=\(journal.session,privacy:.public) reason=\(detail,privacy:.public)")
                    V12DiagnosticArchive.shared.submit(journal.diagnosticSnapshot())
                    self.report("FAIL: "+detail)
                    DispatchQueue.main.async{[weak model=self.model] in model?.persist()}
                }
            }
            else {
                guard journal.accepts(frameEpoch) else{return}
                let first=journal.completed(massing:count3D,triangles:completedStatic,issue:issue,resourcesReady:resourcesReady,diagnosticTerrain:libertyCapture ? (libertyReady ? libertyTriangles:0):nil,scope:frameEpoch)
                if first {
                    self.logger.notice("V8_RUNTIME_FIRST_FRAME session=\(journal.session,privacy:.public) massing=\(count3D,privacy:.public) static=\(completedStatic,privacy:.public)")
                }
                if hasLines && issue == nil { self.logFirstMassing(count3D) }
                if completedStatic > 0 && issue == nil { self.logStatic(completedStatic) }
                let boroughVisible=boroughDraw?.completedCount ?? 0
                let gpuMS=cb.gpuEndTime>cb.gpuStartTime ? (cb.gpuEndTime-cb.gpuStartTime)*1000 : -1
                self.model.frameGovernor.complete(cpu:cpuMS,gpu:gpuMS,thermal:thermal,pressure:pressureLevel,canPromote:canPromote && resourcesReady && issue==nil)
                if logMetrics {
                    let pacing=self.model.frameGovernor.snapshot()
                    self.logger.notice("V10_A15_RUNTIME session=\(journal.session,privacy:.public) target=\(pacing.targetFPS,privacy:.public) submitted=\(pacing.submitted,privacy:.public) completed=\(pacing.completed,privacy:.public) backpressure=\(pacing.backpressure,privacy:.public) metal_allocated=\(metalAllocated,privacy:.public) headroom=\(headroom,privacy:.public) near_budget_mib=\(cacheLimit,privacy:.public)")
                    journal.record("a15","target=\(pacing.targetFPS) submitted=\(pacing.submitted) completed=\(pacing.completed) backpressure=\(pacing.backpressure) metal=\(metalAllocated) headroom=\(headroom) nearMiB=\(cacheLimit)")
                }
                if logMetrics && resourcesReady && issue==nil {
                    self.logger.notice("V10_FLIGHT_COMPLETED session=\(journal.session,privacy:.public) triangles=\(heliTriangles,privacy:.public) altitude=\(flight.altitude,privacy:.public)")
                    self.logger.notice("V10_RIDE_COMPLETED session=\(journal.session,privacy:.public) mode=\(rideMode,privacy:.public) triangles=\(rideTriangles,privacy:.public) speed=\(ride.speed,privacy:.public)")
                    self.logger.notice("V10_WALK_COMPLETED session=\(journal.session,privacy:.public) triangles=\(personTriangles,privacy:.public) distance=\(walk.distance,privacy:.public)")
                    self.logger.notice("V9_VEHICLES_COMPLETED session=\(journal.session,privacy:.public) actors=\(actors,privacy:.public) taxis=\(taxiCount,privacy:.public) brakes=\(brakeCount,privacy:.public)")
                    self.logger.notice("V9_TREES_COMPLETED session=\(journal.session,privacy:.public) instances=\(trees,privacy:.public) triangles=\(treeTriangles,privacy:.public)")
                    self.logger.notice("V9_FURNITURE_COMPLETED session=\(journal.session,privacy:.public) instances=\(furnitureInstances,privacy:.public) triangles=\(furnitureTriangles,privacy:.public)")
                    self.logger.notice("V9_STREET_COMPLETED session=\(journal.session,privacy:.public) triangles=\(streetTriangles,privacy:.public)")
                }
                if self.libertyCapture && logMetrics && libertyReady && issue==nil {
                    self.logger.notice("V11_LIBERTY_CAPTURE session=\(journal.session,privacy:.public) legacy=\(captureLegacy,privacy:.public) x=\(savedObserver.x,privacy:.public) z=\(savedObserver.z,privacy:.public) yaw=\(captureYaw,privacy:.public) terrain=\(terrainTriangles,privacy:.public) liberty=\(libertyTriangles,privacy:.public) io=\(libertyPending,privacy:.public) pressure=\(pressureLevel,privacy:.public)")
                }
                if facadeComparison && !self.libertyCapture && logMetrics && resourcesReady && issue==nil {
                    self.logger.notice("V9_FACADE_CAPTURE session=\(journal.session,privacy:.public) legacy=\(captureLegacy,privacy:.public) x=\(savedObserver.x,privacy:.public) z=\(savedObserver.z,privacy:.public) yaw=\(captureYaw,privacy:.public) mass=\(count3D,privacy:.public) static=\(completedStatic,privacy:.public) borough=\(boroughVisible,privacy:.public) scenery=\(sceneryTriangles,privacy:.public) terrain=\(terrainTriangles,privacy:.public) actors=\(actors,privacy:.public) io=\(captureIO,privacy:.public) pressure=\(pressureLevel,privacy:.public)")
                }
                if logMetrics {self.logFrameMetrics(cpu:cpuMS,gpu:gpuMS,cache:cpuBytes,buffers:gpuBytes,pressure:pressureLevel,thermal:thermal,candidates:boroughCount,visible:boroughVisible)}
                if first || logMetrics {
                    if let issue {journal.record("resource",issue)}
                    if logMetrics {
                        self.model.performance.append(.init(cpuMS:cpuMS,gpuMS:gpuMS,completedFrames:journal.snapshot().frames,cacheBytes:cpuBytes,bufferBytes:gpuBytes,pressure:pressureLevel,thermal:thermal,time:now))
                        journal.record("coverage","visual=\(snapshot.chunks.count) ground=\(staticSnapshot.chunks.count) physics=\(physicalIDs.count)")
                        journal.record("environment","\(timeMode.rawValue) weather=\(weatherPhase) rain=\(weatherUniform.y) cloud=\(weatherUniform.z) retainedWater=\(weatherUniform.w) lamps=\(lampCount)")
                        journal.record("frame","cpu=\(cpuMS) gpu=\(gpuMS) cache=\(cpuBytes) buffers=\(gpuBytes) visible=\(boroughVisible)/\(boroughCount) pressure=\(pressureLevel)")}
                    let safeCheckpoint:V8ObserverCheckpoint? = !self.libertyCapture && resourcesReady && issue==nil && count3D>100 && completedStatic>100 && journal.snapshot().phase != .suspended && journal.snapshot().phase != .failed ? savedObserver:nil
                    DispatchQueue.main.async{[weak model=self.model] in model?.persist(checkpoint:safeCheckpoint,scope:frameEpoch)}
                }
                if shouldReport {
                    self.report((hasLines && issue == nil ? message.replacingOccurrences(of:"GPU submitted",with:"GPU completed") : message) +
                        String(format:" / pressure \(pressureLevel) / borough visible %d / CPU %.1f ms GPU %.1f ms / cache %.1f MiB buffers %.1f MiB",boroughVisible,cpuMS,gpuMS,Double(cpuBytes)/1048576,Double(gpuBytes)/1048576),scope:frameEpoch)
                }
            }
        }
        command.present(drawable)
        submitted = true
        model.frameGovernor.submit()
        command.commit()
    }
}
