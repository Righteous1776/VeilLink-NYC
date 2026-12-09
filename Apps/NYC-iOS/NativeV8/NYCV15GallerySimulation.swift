import Foundation

struct V15GalleryInput:Equatable {
    var horizontal:Double=0
    var vertical:Double=0
    var depth:Double=0
    var yaw:Double=0
    static let neutral=Self()
    var sanitized:Self {
        func safe(_ value:Double)->Double {
            value.isFinite ? max(-1,min(1,value)):0
        }
        return .init(horizontal:safe(horizontal),vertical:safe(vertical),
                     depth:safe(depth),yaw:safe(yaw))
    }
    var idle:Bool {
        let s=sanitized
        return abs(s.horizontal)<0.08 && abs(s.vertical)<0.08 &&
            abs(s.depth)<0.08 && abs(s.yaw)<0.08
    }
}
enum V15GalleryInputOwner:Equatable {
    case none,touch,controller
}
struct V15GalleryInputArbiter {
    private(set) var owner:V15GalleryInputOwner = .none
    private var controllerArmed=false
    private var touch=V15GalleryInput.neutral
    private var controller=V15GalleryInput.neutral
    mutating func setTouch(_ value:V15GalleryInput,active:Bool) {
        touch=active ? value.sanitized:.neutral
        if active {
            owner = .touch
            controllerArmed=false
        } else if owner == .touch {
            owner = .none
            controllerArmed=false
        }
    }
    mutating func setController(_ value:V15GalleryInput,connected:Bool) {
        controller=connected ? value.sanitized:.neutral
        guard connected else {
            if owner == .controller {owner = .none}
            controllerArmed=false
            return
        }
        guard owner != .touch else {return}
        if controller.idle {
            controllerArmed=true
            if owner == .controller {owner = .none}
        } else if controllerArmed {
            owner = .controller
        }
    }
    var value:V15GalleryInput {
        switch owner {
        case .none:return .neutral
        case .touch:return touch
        case .controller:return controller
        }
    }
    mutating func reset() {
        owner = .none
        controllerArmed=false
        touch = .neutral
        controller = .neutral
    }
}
struct V15GalleryPose:Codable,Equatable {
    var position:V15GalleryVector
    var yaw:Double
    var valid:Bool {
        position.valid && yaw.isFinite && abs(yaw)<=Double.pi+0.001
    }
}
struct V15GalleryProfile:Codable,Equatable {
    var schema=1
    var revision:UInt64=0
    var layoutRevision:String
    var pose:V15GalleryPose
    var collected:[String]=[]
    var score=0
    init(layout:V15GalleryLayout) {
        layoutRevision=layout.revision
        pose = .init(position:layout.spawn,yaw:0)
    }
    func compatible(_ layout:V15GalleryLayout)->Bool {
        guard schema==1,revision<=1_000_000_000,layoutRevision==layout.revision,
              pose.valid,layout.clear(pose.position),collected.count<=layout.exhibits.count,
              Set(collected).count==collected.count,
              collected.allSatisfy({layout.exhibit($0) != nil}) else{return false}
        let expected=collected.compactMap{layout.exhibit($0)?.points}.reduce(0,+)
        return score==expected
    }
}
struct V15GallerySnapshot:Equatable {
    let pose:V15GalleryPose
    let speed:Double
    let collected:[String]
    let score:Int
    let nearby:V15GalleryExhibit?
    let tick:UInt64
    let paused:Bool
    var complete:Bool {nearby.map{collected.contains($0.id)} ?? false}
}
struct V15GallerySimulation {
    static let fixedStep=1.0/60.0
    let layout:V15GalleryLayout
    private(set) var profile:V15GalleryProfile
    private(set) var velocity=V15GalleryVector.zero
    private(set) var paused=true
    private(set) var tick:UInt64=0
    private var accumulator:Double=0
    init(layout:V15GalleryLayout,profile:V15GalleryProfile) throws {
        guard profile.compatible(layout) else{throw V15GalleryError.profile}
        self.layout=layout
        self.profile=profile
    }
    var snapshot:V15GallerySnapshot {
        .init(pose:profile.pose,speed:velocity.length,collected:profile.collected,score:profile.score,
              nearby:layout.nearest(profile.pose.position,maximum:3),tick:tick,paused:paused)
    }
    mutating func setPaused(_ value:Bool) {
        paused=value
        accumulator=0
        velocity = .zero
    }
    mutating func advance(elapsed:Double,input:V15GalleryInput) {
        guard !paused,elapsed.isFinite,elapsed>0 else{return}
        accumulator += min(elapsed,0.1)
        var steps=0
        while accumulator>=Self.fixedStep && steps<6 {
            integrate(input.sanitized)
            accumulator -= Self.fixedStep
            steps += 1
        }
        if steps==6 {accumulator=min(accumulator,Self.fixedStep)}
    }
    private mutating func integrate(_ input:V15GalleryInput) {
        let dt=Self.fixedStep
        var yaw=profile.pose.yaw+input.yaw*dt*1.25
        if yaw>Double.pi {yaw-=2*Double.pi}
        if yaw < -Double.pi {yaw+=2*Double.pi}
        let forward=V15GalleryVector(x:sin(yaw),y:0,z:-cos(yaw))
        let right=V15GalleryVector(x:cos(yaw),y:0,z:sin(yaw))
        let desired=forward * input.depth + right * input.horizontal +
            V15GalleryVector(x:0,y:input.vertical,z:0)
        let target=desired.normalized*min(1,desired.length)*4.5
        velocity=velocity+(target-velocity)*min(1,dt*8)
        var position=profile.pose.position
        // Bounded axis motion; fixed step is much smaller than the thinnest pillar.
        let delta=velocity*dt
        let px=layout.bounds.clamp(position + .init(x:delta.x,y:0,z:0))
        if layout.clear(px) {position=px} else {velocity.x=0}
        let py=layout.bounds.clamp(position + .init(x:0,y:delta.y,z:0))
        if layout.clear(py) {position=py} else {velocity.y=0}
        let pz=layout.bounds.clamp(position + .init(x:0,y:0,z:delta.z))
        if layout.clear(pz) {position=pz} else {velocity.z=0}
        profile.pose = .init(position:position,yaw:yaw)
        tick &+= 1
    }
    mutating func collect(_ id:String)->Bool {
        guard !paused,velocity.length<=0.8,
              let near=snapshot.nearby,near.id==id,
              !profile.collected.contains(id) else{return false}
        profile.collected.append(id)
        profile.collected.sort()
        profile.score += near.points
        return true
    }
    mutating func returnToStart() {
        profile.pose = .init(position:layout.spawn,yaw:0)
        velocity = .zero
        accumulator=0
    }
    mutating func acknowledgeSave(_ revision:UInt64) {
        profile.revision=revision
    }
}
final class V15GalleryStore {
    static let maximumBytes=32*1024
    private let url:URL
    private(set) var protected=false
    init(url:URL) {self.url=url}
    func load(_ layout:V15GalleryLayout)throws->V15GalleryProfile {
        guard FileManager.default.fileExists(atPath:url.path) else{return .init(layout:layout)}
        do {
            let meta=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard meta.isRegularFile==true,let size=meta.fileSize,
                  (1...Self.maximumBytes).contains(size) else{throw V15GalleryError.profile}
            let data=try Data(contentsOf:url)
            guard (1...Self.maximumBytes).contains(data.count) else{throw V15GalleryError.profile}
            let profile=try JSONDecoder().decode(V15GalleryProfile.self,from:data)
            guard profile.compatible(layout) else{throw V15GalleryError.profile}
            return profile
        } catch {
            protected=true
            throw error
        }
    }
    func save(_ profile:V15GalleryProfile,layout:V15GalleryLayout)throws {
        guard !protected else{throw V15GalleryError.protectedSave}
        guard profile.compatible(layout) else{throw V15GalleryError.profile}
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        let data=try encoder.encode(profile)
        guard data.count<=Self.maximumBytes else{throw V15GalleryError.profile}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),
                                                withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
}
final class V15GalleryRuntime {
    private let store:V15GalleryStore
    private(set) var simulation:V15GallerySimulation
    private var lastSaved:V15GalleryProfile
    init(layout:V15GalleryLayout,store:V15GalleryStore)throws {
        self.store=store
        let profile=try store.load(layout)
        simulation=try .init(layout:layout,profile:profile)
        lastSaved=profile
    }
    var snapshot:V15GallerySnapshot {simulation.snapshot}
    func pause(_ value:Bool) {simulation.setPaused(value)}
    func advance(_ elapsed:Double,input:V15GalleryInput) {
        simulation.advance(elapsed:elapsed,input:input)
    }
    private func save(_ next:inout V15GallerySimulation)throws {
        var profile=next.profile
        guard profile != lastSaved else{return}
        guard lastSaved.revision<1_000_000_000 else{throw V15GalleryError.profile}
        profile.revision=lastSaved.revision+1
        try store.save(profile,layout:next.layout)
        next.acknowledgeSave(profile.revision)
        lastSaved=profile
    }
    func collect(_ id:String)throws {
        var next=simulation
        guard next.collect(id) else{throw V15GalleryError.unavailable}
        try save(&next)
        simulation=next
    }
    func home()throws {
        var next=simulation
        next.returnToStart()
        try save(&next)
        simulation=next
    }
    func checkpoint()throws {
        var next=simulation
        try save(&next)
        simulation=next
    }
}
