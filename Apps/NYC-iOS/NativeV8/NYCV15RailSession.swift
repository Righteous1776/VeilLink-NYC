import Foundation

struct V15RailGameSave:Codable,Equatable {
    let schema:Int
    let route:V15RailCheckpoint
    let passenger:V15RailPassengerState
    let camera:V15RailCameraMode
    let automatic:Bool
}
struct V15RailGameFrame:Equatable {
    let rail:V15RailSnapshot
    let passenger:V15RailPassengerState
    let camera:V15RailCameraMode
    let automatic:Bool
    let paused:Bool
    let action:V15RailPassengerAction
    let ready:Bool
}
struct V15RailGame {
    let district:V15RailDistrict
    private(set) var runtime:V15RailRuntime
    private(set) var journey=V15RailJourneyState()
    private(set) var automatic=true
    private(set) var paused=false
    private var throttle=0.0
    private var brake=0.0
    init(district:V15RailDistrict)throws {
        self.district=district
        runtime=try V15RailRuntime(route:district.route,profile:district.source.vehicle)
    }
    var frame:V15RailGameFrame? {
        guard let rail=runtime.snapshot() else { return nil }
        return .init(rail:rail,passenger:journey.passenger,camera:journey.camera,
                     automatic:automatic,paused:paused,action:journey.available(rail),ready:true)
    }
    var save:V15RailGameSave {
        .init(schema:1,route:runtime.checkpoint,passenger:journey.passenger,
              camera:journey.camera,automatic:automatic)
    }
    mutating func setInput(throttle:Double,brake:Double) {
        guard !paused else { release();return }
        self.throttle=throttle.isFinite ? min(1,max(0,throttle)):0
        self.brake=brake.isFinite ? min(1,max(0,brake)):1
    }
    mutating func release() {
        throttle=0
        brake=0
    }
    mutating func setAutomatic(_ value:Bool) {
        automatic=value
        release()
    }
    mutating func setPaused(_ value:Bool) {
        paused=value
        release()
        if value {
            runtime.advance(seconds:V15RailRuntime.step,input:.init(paused:true)){_ in true}
        }
    }
    mutating func selectCamera(_ mode:V15RailCameraMode) {
        journey.camera=mode
    }
    mutating func destination(_ index:Int) {
        journey.destination(index,stations:district.platforms.count)
    }
    mutating func interact()->Bool {
        guard !paused,let rail=runtime.snapshot() else { return false }
        return journey.interact(rail)
    }
    mutating func advance(_ seconds:Double,visibleSections:Set<String>) {
        let district=self.district
        let input=V15RailInput(throttle:throttle,brake:brake,automatic:automatic,paused:paused)
        // Pause the simulated service for the player at a boarding or
        // destination platform until an explicit interaction or skip action.
        if let frame=frame,frame.action != .none { return }
        runtime.advance(seconds:seconds,input:input){sample in
            district.resident(sample) && visibleSections.contains(sample.segment)
        }
    }
    mutating func restore(_ save:V15RailGameSave,visibleSections:Set<String>)throws {
        guard save.schema==1 else { throw V15RailDistrictFault.incompatible }
        var next=runtime
        let district=self.district
        try next.restore(save.route){district.resident($0) && visibleSections.contains($0.segment)}
        guard let frame=next.snapshot() else { throw V15RailDistrictFault.incompatible }
        var nextJourney=journey
        try nextJourney.restore(save.passenger,camera:save.camera,frame:frame,
            stations:district.platforms.count,cars:district.source.vehicle.cars)
        runtime=next
        journey=nextJourney
        automatic=save.automatic
        paused=false
        release()
    }
}
enum V15RailSaveFault:Error,Equatable {
    case tooLarge,unsupported,invalid,protected
}
struct V15RailGameStore {
    private struct Envelope:Codable {
        let schema:Int
        let payload:Data
        let checksum:String
    }
    static let maxBytes=32*1024
    let url:URL
    // Integrity only, not authentication. No secrets in the game checkpoint.
    static func checksum(_ bytes:Data)->String {
        var hash:UInt64=14695981039346656037
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash,radix:16)
    }
    static func encode(_ save:V15RailGameSave)throws->Data {
        guard save.schema==1 else { throw V15RailSaveFault.unsupported }
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        let payload=try encoder.encode(save)
        guard payload.count<=maxBytes/2 else { throw V15RailSaveFault.tooLarge }
        let data=try encoder.encode(Envelope(schema:1,payload:payload,checksum:checksum(payload)))
        guard data.count<=maxBytes else { throw V15RailSaveFault.tooLarge }
        return data
    }
    static func decode(_ data:Data)throws->V15RailGameSave {
        guard data.count<=maxBytes else { throw V15RailSaveFault.tooLarge }
        let envelope=try JSONDecoder().decode(Envelope.self,from:data)
        guard envelope.schema==1 else { throw V15RailSaveFault.unsupported }
        guard envelope.payload.count<=maxBytes/2,checksum(envelope.payload)==envelope.checksum else {
            throw V15RailSaveFault.invalid
        }
        let save=try JSONDecoder().decode(V15RailGameSave.self,from:envelope.payload)
        guard save.schema==1 else { throw V15RailSaveFault.unsupported }
        return save
    }
    func load()throws->V15RailGameSave? {
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Self.maxBytes+1
        guard size<=Self.maxBytes else { throw V15RailSaveFault.tooLarge }
        return try Self.decode(Data(contentsOf:url))
    }
    func write(_ value:V15RailGameSave)throws {
        // Do not overwrite an incompatible or unreadable existing file.
        if FileManager.default.fileExists(atPath:url.path) {
            do { _=try load() }
            catch { throw V15RailSaveFault.protected }
        }
        let data=try Self.encode(value)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
    func clear()throws {
        if FileManager.default.fileExists(atPath:url.path) {
            try FileManager.default.removeItem(at:url)
        }
    }
}
struct V15RailViewFrame {
    let position,target:V15RailPoint
    let fieldOfView:Double
}
enum V15RailCameraMath {
    static func relative(_ sample:V15RailRoute.Sample,right:Double,up:Double,back:Double)->V15RailPoint {
        let s=sin(sample.heading),c=cos(sample.heading)
        return .init(x:sample.position.x+c*right-s*back,
                     y:sample.position.y+up,
                     z:sample.position.z+s*right+c*back)
    }
    static func frame(_ game:V15RailGameFrame,district:V15RailDistrict)->V15RailViewFrame? {
        guard let first=game.rail.cars.first else { return nil }
        let sample=first.center
        switch game.camera {
        case .cabin:
            return .init(position:relative(sample,right:0,up:2.1,back:-3),
                         target:relative(sample,right:0,up:2.0,back:-24),fieldOfView:72)
        case .chase:
            let tunnel=sample.layer == .tunnel
            return .init(position:relative(sample,right:tunnel ? 0:9,up:tunnel ? 4:8,back:22),
                         target:relative(sample,right:0,up:1.6,back:-8),fieldOfView:58)
        case .platform:
            guard let platform=district.platform(game.passenger.station) else { return nil }
            let side=Double(platform.info.side)
            return .init(position:relative(platform.center,right:side*5,up:2.4,back:14),
                         target:relative(platform.center,right:0,up:1.5,back:-6),fieldOfView:63)
        case .overview:
            if sample.layer == .tunnel {
                return .init(position:relative(sample,right:0,up:4.4,back:26),
                             target:relative(sample,right:0,up:1.3,back:-12),fieldOfView:66)
            }
            return .init(position:relative(sample,right:36,up:48,back:42),
                         target:relative(sample,right:0,up:0,back:0),fieldOfView:55)
        }
    }
}
