import Foundation

enum V15RailDistrictFault:Error,Equatable {
    case invalidCatalog
    case invalidStation
    case invalidPassenger
    case incompatible
    case unavailable
}
struct V15RailStationInfo:Codable,Equatable,Identifiable {
    let id:String
    let title:String
    let chinese:String
    let platformLength:Double
    let side:Int
    let color:Int
    func valid(profile:V15RailVehicleProfile)->Bool {
        V15RailRoute.identity(id) && !title.isEmpty && title.utf8.count<=96 &&
        !chinese.isEmpty && chinese.utf8.count<=96 &&
        platformLength.isFinite && platformLength>=profile.span+4 &&
        platformLength<=120 && (side == -1 || side == 1) && (0...3).contains(color)
    }
}
struct V15RailDistrictSource:Codable,Equatable {
    let schema:Int
    let route:V15RailRouteSource
    let stations:[V15RailStationInfo]
    let vehicle:V15RailVehicleProfile
    let attribution:String
}
struct V15RailVisualSpan:Equatable {
    let start,end:V15RailRoute.Sample
    var length:Double { start.position.distance(end.position) }
}
struct V15RailPlatform:Equatable {
    let info:V15RailStationInfo
    let stop:V15RailStop
    let center:V15RailRoute.Sample
    let start,end:Double
}
struct V15RailDistrict {
    static let maximumBytes=512*1024
    let source:V15RailDistrictSource
    let route:V15RailRoute
    let platforms:[V15RailPlatform]
    let spans:[V15RailVisualSpan]
    let sections:[String]
    init(source:V15RailDistrictSource)throws {
        guard source.schema==1,source.vehicle.valid,
              source.attribution=="NYC original fictional district",
              source.stations.count==source.route.stops.count,
              (2...12).contains(source.stations.count) else { throw V15RailDistrictFault.invalidCatalog }
        let route=try V15RailRoute(source.route)
        guard route.length<=2400,source.vehicle.cars<=4 else { throw V15RailDistrictFault.invalidCatalog }
        var platforms=[V15RailPlatform]()
        var previousEnd=0.0
        for (info,stop) in zip(source.stations,route.stops) {
            guard info.id==stop.id,info.valid(profile:source.vehicle) else { throw V15RailDistrictFault.invalidStation }
            let centerOffset=stop.offset-source.vehicle.span/2
            let start=centerOffset-info.platformLength/2
            let end=centerOffset+info.platformLength/2
            guard start>=previousEnd,end<=route.length,
                  let center=route.sample(centerOffset),
                  let beginning=route.sample(start),let ending=route.sample(end),
                  beginning.layer==center.layer,ending.layer==center.layer,
                  beginning.segment==center.segment,ending.segment==center.segment,
                  abs(beginning.pitch)<0.001,abs(ending.pitch)<0.001,
                  abs(atan2(sin(beginning.heading-ending.heading),cos(beginning.heading-ending.heading)))<0.001
                  else { throw V15RailDistrictFault.invalidStation }
            previousEnd=end
            platforms.append(.init(info:info,stop:stop,center:center,start:start,end:end))
        }
        var spans=[V15RailVisualSpan]()
        var offset=0.0
        // Preserve every original seam, rather than making one chord across
        // the end of a curved or layered piece of rail.
        for segment in source.route.segments {
            for (first,last) in zip(segment.points,segment.points.dropFirst()) {
                let length=first.distance(last)
                let count=max(1,Int(ceil(length/8)))
                for index in 0..<count {
                    let low=offset+length*Double(index)/Double(count)
                    let high=offset+length*Double(index+1)/Double(count)
                    let heading=atan2(last.x-first.x,-(last.z-first.z))
                    let pitch=atan2(last.y-first.y,first.horizontal(last))
                    let begin=V15RailRoute.Sample(position:first.mix(last,Double(index)/Double(count)),
                        heading:heading,pitch:pitch,layer:segment.layer,segment:segment.id,offset:low)
                    let finish=V15RailRoute.Sample(position:first.mix(last,Double(index+1)/Double(count)),
                        heading:heading,pitch:pitch,layer:segment.layer,segment:segment.id,offset:high)
                    spans.append(.init(start:begin,end:finish))
                }
                offset+=length
            }
        }
        guard spans.count<=512 else { throw V15RailDistrictFault.invalidCatalog }
        self.source=source
        self.route=route
        self.platforms=platforms
        self.spans=spans
        self.sections=source.route.segments.map(\.id)
    }
    init(data:Data)throws {
        guard !data.isEmpty,data.count<=Self.maximumBytes else { throw V15RailDistrictFault.invalidCatalog }
        try self.init(source:JSONDecoder().decode(V15RailDistrictSource.self,from:data))
    }
    func platform(_ index:Int)->V15RailPlatform? {
        platforms.indices.contains(index) ? platforms[index]:nil
    }
    func resident(_ sample:V15RailRoute.Sample)->Bool {
        sample.offset>=0 && sample.offset<=route.length &&
        sample.position.valid && sections.contains(sample.segment)
    }
    static func original()throws->Self {
        // Authored imaginary district, coordinates local to this scene only.
        // All straight platforms have explicit track heights.
        func point(_ x:Double,_ y:Double,_ z:Double)->V15RailPoint {
            .init(x:x,y:y,z:z)
        }
        let segments:[V15RailSegment]=[
            .init(id:"garden",layer:.surface,authority:"original-r1",points:[
                point(0,0,0),point(0,0,-120)
            ]),
            .init(id:"rise",layer:.elevated,authority:"original-r1",points:[
                point(0,0,-120),point(0,10,-220)
            ]),
            .init(id:"sky",layer:.elevated,authority:"original-r1",points:[
                point(0,10,-220),point(0,10,-350)
            ]),
            .init(id:"bend",layer:.elevated,authority:"original-r1",points:[
                point(0,10,-350),point(8,10,-400),point(32,10,-460)
            ]),
            .init(id:"fall",layer:.tunnel,authority:"original-r1",points:[
                point(32,10,-460),point(56,0,-520),point(80,-8,-580)
            ]),
            .init(id:"below",layer:.tunnel,authority:"original-r1",points:[
                point(80,-8,-580),point(104,-8,-640),point(128,-8,-700)
            ])
        ]
        let lengths=segments.map { segment in
            zip(segment.points,segment.points.dropFirst()).reduce(0.0) {
                $0+$1.0.distance($1.1)
            }
        }
        let skyStart=lengths[0]+lengths[1]
        let belowStart=lengths.dropLast().reduce(0,+)
        let stops:[V15RailStop]=[
            .init(id:"garden",offset:66,dwellTicks:540),
            .init(id:"sky",offset:skyStart+76,dwellTicks:540),
            .init(id:"below",offset:belowStart+76,dwellTicks:540)
        ]
        let info:[V15RailStationInfo]=[
            .init(id:"garden",title:"Garden Exchange",chinese:"花园站",platformLength:38,side:1,color:0),
            .init(id:"sky",title:"Sky Terrace",chinese:"天台站",platformLength:38,side:1,color:1),
            .init(id:"below",title:"Blue Gallery",chinese:"蓝廊站",platformLength:38,side:-1,color:2)
        ]
        let route=V15RailRouteSource(schema:1,id:"nyc-fictional-rail",revision:"original-1",segments:segments,stops:stops)
        return try Self(source:.init(schema:1,route:route,stations:info,vehicle:.shuttle,
                                     attribution:"NYC original fictional district"))
    }
}
enum V15RailCameraMode:String,Codable,CaseIterable {
    case chase,cabin,platform,overview
}
enum V15RailPassengerPhase:String,Codable {
    case platform,aboard,complete
}
struct V15RailPassengerState:Codable,Equatable {
    var phase:V15RailPassengerPhase = .platform
    var station=0
    var destination=2
    var boardedTick:UInt64?
    var completedTick:UInt64?
    var car=0
    var rides=0
    func valid(stations:Int,cars:Int,tick:UInt64)->Bool {
        guard stations>=2,(0..<stations).contains(station),
              (0..<stations).contains(destination),station<=destination,
              (0..<cars).contains(car),(0...10000).contains(rides) else { return false }
        switch phase {
        case .platform:return boardedTick==nil && completedTick==nil
        case .aboard:
            guard let boardedTick else { return false }
            return boardedTick<=tick && completedTick==nil && station<destination
        case .complete:
            guard let boardedTick,let completedTick else { return false }
            return station==destination && boardedTick<=completedTick && completedTick<=tick && rides>0
        }
    }
}
enum V15RailPassengerAction:Equatable {
    case board,exit,none
}
struct V15RailJourneyState:Equatable {
    private(set) var passenger=V15RailPassengerState()
    var camera:V15RailCameraMode = .platform
    init(stations:Int=3){
        passenger.destination=min(2,max(0,stations-1))
    }
    mutating func prepareNextRide(destination:Int,frame:V15RailSnapshot,stations:Int)->Bool{
        guard passenger.phase == .complete, frame.doorsOpen,frame.speed==0,
              frame.nextStop==passenger.station,
              destination>passenger.station,destination<stations else{return false}
        passenger.phase = .platform
        passenger.destination=destination
        passenger.boardedTick=nil
        passenger.completedTick=nil
        passenger.car=0
        camera = .platform
        return true
    }
    mutating func selectCar(_ index:Int,cars:Int)->Bool{
        guard passenger.phase == .aboard,(0..<cars).contains(index) else{return false}
        passenger.car=index
        return true
    }
    mutating func destination(_ index:Int,stations:Int) {
        guard passenger.phase == .platform,index>passenger.station,index<stations else { return }
        passenger.destination=index
    }
    func available(_ frame:V15RailSnapshot)->V15RailPassengerAction {
        guard frame.doorsOpen,frame.speed==0 else { return .none }
        switch passenger.phase {
        case .platform:return frame.nextStop==passenger.station && passenger.destination>passenger.station ? .board:.none
        case .aboard:return frame.nextStop==passenger.destination ? .exit:.none
        case .complete:return .none
        }
    }
    mutating func interact(_ frame:V15RailSnapshot)->Bool {
        switch available(frame) {
        case .none:return false
        case .board:
            passenger.phase = .aboard
            passenger.boardedTick=frame.tick
            passenger.car=0
            camera = .cabin
        case .exit:
            passenger.phase = .complete
            passenger.station=passenger.destination
            passenger.completedTick=frame.tick
            passenger.rides=min(10000,passenger.rides+1)
            camera = .platform
        }
        return true
    }
    mutating func restore(_ state:V15RailPassengerState,camera:V15RailCameraMode,
                          frame:V15RailSnapshot,stations:Int,cars:Int)throws {
        guard state.valid(stations:stations,cars:cars,tick:frame.tick) else {
            throw V15RailDistrictFault.invalidPassenger
        }
        switch state.phase{
        case .platform:
            guard frame.nextStop==state.station,frame.speed==0,
                  frame.doorsOpen || (frame.phase == .held && frame.dwellRemaining>0) else{
                throw V15RailDistrictFault.invalidPassenger
            }
        case .aboard:
            guard frame.nextStop>=state.station,frame.nextStop<=state.destination else{
                throw V15RailDistrictFault.invalidPassenger
            }
        case .complete:
            guard frame.nextStop>=state.station else{
                throw V15RailDistrictFault.invalidPassenger
            }
        }
        passenger=state
        self.camera=camera
    }
}


// MARK: - Continuous-world fictional rail placement inventory

/// Candidate-only rigid registration into the game's existing meter frame.
/// Never derive placement from the original district's local origin or
/// substitute bare-earth elevation for an elevated/tunnel track.
struct V15RailWorldRegistration: Equatable {
    let worldRevision: String
    let routeID: String
    let routeRevision: String
    let origin: V15RailPoint
    let yaw: Double

    static func digest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    var valid: Bool {
        Self.digest(worldRevision) && V15RailRoute.identity(routeID) &&
        V15RailRoute.identity(routeRevision) && origin.valid &&
        yaw.isFinite && abs(yaw) <= Double.pi
    }

    func matches(_ route: V15RailRoute) -> Bool {
        valid && routeID == route.id && routeRevision == route.revision
    }

    func world(_ local: V15RailPoint) -> V15RailPoint? {
        guard valid, local.valid else { return nil }
        let c = cos(yaw), s = sin(yaw)
        let result = V15RailPoint(
            x: origin.x + local.x*c - local.z*s,
            y: origin.y + local.y,
            z: origin.z + local.x*s + local.z*c
        )
        return result.valid ? result:nil
    }

    func local(_ world: V15RailPoint) -> V15RailPoint? {
        guard valid, world.valid else { return nil }
        let c = cos(yaw), s = sin(yaw)
        let x = world.x-origin.x, z = world.z-origin.z
        let result = V15RailPoint(x:x*c+z*s,y:world.y-origin.y,z:-x*s+z*c)
        return result.valid ? result:nil
    }

    func world(_ sample: V15RailRoute.Sample) -> V15RailRoute.Sample? {
        guard let position = world(sample.position),
              sample.heading.isFinite, sample.pitch.isFinite,
              sample.offset.isFinite, sample.offset >= 0 else { return nil }
        // Existing heading convention is atan2(dx,-dz). The positive
        // rotation used above adds yaw to that heading.
        let h = sample.heading+yaw
        return .init(position:position,heading:atan2(sin(h),cos(h)),
                     pitch:sample.pitch,layer:sample.layer,
                     segment:sample.segment,offset:sample.offset)
    }
}

struct V15RailWorldCell: Hashable, Comparable {
    let x: Int
    let z: Int

    init(x:Int,z:Int){ self.x=x;self.z=z }

    init?(_ point: V15RailPoint) {
        guard point.valid else { return nil }
        x=Int(floor(point.x/64))
        z=Int(floor(point.z/64))
    }

    static func < (a:Self,b:Self)->Bool {
        a.x == b.x ? a.z < b.z : a.x < b.x
    }

    /// Conservative cell inventory for a bounded original visual span.
    /// Adjacent cells near a boundary remain explicit dependencies.
    /// Includes a small authored game-scene margin; no collision authority.
    static func enclosing(_ a:V15RailPoint,_ b:V15RailPoint,
                          margin:Double)->Set<Self>? {
        guard a.valid,b.valid,margin.isFinite,(0...8).contains(margin),
              a.distance(b)<=12 else { return nil }
        let lowX=Int(floor((min(a.x,b.x)-margin)/64))
        let highX=Int(floor((max(a.x,b.x)+margin)/64))
        let lowZ=Int(floor((min(a.z,b.z)-margin)/64))
        let highZ=Int(floor((max(a.z,b.z)+margin)/64))
        guard highX-lowX<=1,highZ-lowZ<=1 else { return nil }
        var result=Set<Self>()
        for x in lowX...highX {
            for z in lowZ...highZ { result.insert(.init(x:x,z:z)) }
        }
        return result
    }
}

/// A layer and source segment remain part of the membership identity;
/// surface geometry in a cell cannot qualify a tunnel in the same cell.
struct V15RailWorldMembership: Hashable {
    let cell: V15RailWorldCell
    let segment: String
    let layer: V15RailLayer
}

struct V15RailWorldInventory {
    struct Span {
        let ordinal: Int
        let start: V15RailRoute.Sample
        let end: V15RailRoute.Sample
        let memberships: Set<V15RailWorldMembership>
    }

    struct Station {
        let index: Int
        let id: String
        let platformCenter: V15RailPoint
        let layer: V15RailLayer
        let memberships: Set<V15RailWorldMembership>
    }

    static let maximumMemberships=2048
    let registration: V15RailWorldRegistration
    let spans: [Span]
    let stations: [Station]
    let memberships: Set<V15RailWorldMembership>

    init(district:V15RailDistrict,registration:V15RailWorldRegistration)throws {
        guard registration.matches(district.route),
              !district.spans.isEmpty,district.spans.count<=512 else {
            throw V15RailDistrictFault.incompatible
        }
        var spans=[Span]()
        var all=Set<V15RailWorldMembership>()
        for (ordinal,source) in district.spans.enumerated() {
            guard let a=registration.world(source.start),
                  let b=registration.world(source.end),
                  a.segment==b.segment,a.layer==b.layer,
                  let cells=V15RailWorldCell.enclosing(a.position,b.position,margin:3) else {
                throw V15RailDistrictFault.invalidCatalog
            }
            let keys=Set(cells.map {
                V15RailWorldMembership(cell:$0,segment:a.segment,layer:a.layer)
            })
            all.formUnion(keys)
            guard all.count<=Self.maximumMemberships else {
                throw V15RailDistrictFault.invalidCatalog
            }
            spans.append(.init(ordinal:ordinal,start:a,end:b,memberships:keys))
        }
        var stations=[Station]()
        for (index,platform) in district.platforms.enumerated() {
            guard let center=registration.world(platform.center) else {
                throw V15RailDistrictFault.invalidStation
            }
            let rows=spans.filter {
                $0.start.offset<=platform.end && $0.end.offset>=platform.start &&
                $0.start.segment==center.segment && $0.start.layer==center.layer
            }
            let keys=Set(rows.flatMap { $0.memberships })
            guard !keys.isEmpty else { throw V15RailDistrictFault.invalidStation }
            stations.append(.init(index:index,id:platform.info.id,
                platformCenter:center.position,layer:center.layer,memberships:keys))
        }
        self.registration=registration
        self.spans=spans
        self.stations=stations
        memberships=all
    }

    private func firstSpan(endingAtOrAfter offset:Double)->Int {
        var low=0,high=spans.count
        while low<high {
            let mid=(low+high)/2
            if spans[mid].end.offset<offset { low=mid+1 }
            else { high=mid }
        }
        return low
    }

    /// Exact interval membership includes both sides of a source seam.
    /// This is a candidate dependency list, never a claim of residency.
    func required(from a:Double,to b:Double)->Set<V15RailWorldMembership>? {
        guard a.isFinite,b.isFinite,a>=0,b>=0,
              let last=spans.last,a<=last.end.offset+1e-8,b<=last.end.offset+1e-8 else { return nil }
        let lower=min(a,b)-1e-8,upper=max(a,b)+1e-8
        var result=Set<V15RailWorldMembership>()
        for i in firstSpan(endingAtOrAfter:lower)..<spans.count {
            let span=spans[i]
            if span.start.offset>upper { break }
            result.formUnion(span.memberships)
        }
        return result.isEmpty ? nil:result
    }

    /// The exact source sample may lie on a seam shared by two spans.
    /// Match the original segment and layer, then validate its mapped position.
    func required(sample:V15RailRoute.Sample)->Set<V15RailWorldMembership>? {
        guard let mapped=registration.world(sample) else { return nil }
        var result=Set<V15RailWorldMembership>()
        for i in firstSpan(endingAtOrAfter:sample.offset-1e-8)..<spans.count {
            let span=spans[i]
            if span.start.offset>sample.offset+1e-8 { break }
            guard span.start.segment==sample.segment,span.start.layer==sample.layer else { continue }
            let delta=span.end.offset-span.start.offset
            guard delta>0 else { continue }
            let t=max(0,min(1,(sample.offset-span.start.offset)/delta))
            let expected=span.start.position.mix(span.end.position,t)
            if expected.distance(mapped.position)<=0.002 {
                result.formUnion(span.memberships)
            }
        }
        return result.isEmpty ? nil:result
    }

    func station(_ index:Int)->Station? {
        stations.indices.contains(index) ? stations[index]:nil
    }
}

/// Read-only coverage proof supplied by the eventual main-world owner.
/// Candidate inventory never creates these receipts. Visual and collision
/// readiness are independent, must belong to the same epoch and frame,
/// and must be refreshed when the main scene is retired.
struct V15RailWorldCoverage: Equatable {
    let worldRevision: String
    let routeID: String
    let routeRevision: String
    let epoch: UInt64
    let frame: UInt64
    let visual: Set<V15RailWorldMembership>
    let contact: Set<V15RailWorldMembership>

    func valid(for inventory:V15RailWorldInventory,epoch current:UInt64,
               frame currentFrame:UInt64)->Bool {
        let registration=inventory.registration
        return current>0 && currentFrame>0 && epoch==current && frame==currentFrame &&
            worldRevision==registration.worldRevision && routeID==registration.routeID &&
            routeRevision==registration.routeRevision &&
            visual.count<=V15RailWorldInventory.maximumMemberships &&
            contact.count<=V15RailWorldInventory.maximumMemberships &&
            visual.isSubset(of:inventory.memberships) && contact.isSubset(of:inventory.memberships)
    }

    func covers(_ keys:Set<V15RailWorldMembership>)->Bool {
        !keys.isEmpty && keys.isSubset(of:visual) && keys.isSubset(of:contact)
    }
}

/// Adapter for an owner-driven fictional game train. No second game world,
/// renderer, player owner, real-world railway placement or automatic entry.
/// Existing isolated rail lab continues to use its own local coverage path.
struct V15RailWorldResidency {
    let inventory: V15RailWorldInventory
    let coverage: V15RailWorldCoverage
    let epoch: UInt64
    let frame: UInt64
    let valid: Bool

    init(inventory:V15RailWorldInventory,coverage:V15RailWorldCoverage,
         epoch:UInt64,frame:UInt64) {
        self.inventory=inventory
        self.coverage=coverage
        self.epoch=epoch
        self.frame=frame
        // Value-owned immutable receipt: validate once, not inside the
        // fixed-step controller's repeated half-metre contact probes.
        valid=coverage.valid(for:inventory,epoch:epoch,frame:frame)
    }

    func resident(_ sample:V15RailRoute.Sample)->Bool {
        guard valid,let keys=inventory.required(sample:sample) else { return false }
        return coverage.covers(keys)
    }

    func covers(from a:Double,to b:Double)->Bool {
        guard valid,let keys=inventory.required(from:a,to:b) else { return false }
        return coverage.covers(keys)
    }

    func stationReady(_ index:Int)->Bool {
        guard valid,let station=inventory.station(index) else { return false }
        return coverage.covers(station.memberships)
    }

    /// Continue the existing fixed-step controller only through admitted
    /// track geometry; when a frame is missing, the runtime holds. This
    /// adapter does not grant player boarding or an external owner lease.
    func advance(_ runtime:inout V15RailRuntime,seconds:Double,input:V15RailInput) {
        guard inventory.registration.matches(runtime.route) else { return }
        runtime.advance(seconds:seconds,input:input,resident:resident)
    }
}


// MARK: - Bounded offscreen service continuity

/// Independently admitted track authority and current visibility exclusion.
/// This receipt is not render/contact evidence for a local player. The
/// world owner must derive it from qualified authored game track and the
/// current main-world observer/streaming scope. A candidate inventory
/// alone cannot produce it. No real transport data is involved.
struct V15RailRemoteCoverage:Equatable {
    let worldRevision,routeID,routeRevision,service:String
    let epoch,frame:UInt64
    let admitted:Set<V15RailWorldMembership>
    let offscreen:Set<V15RailWorldMembership>
    let localInterest:Set<V15RailWorldMembership>

    func valid(for inventory:V15RailWorldInventory,identity:String,
               epoch current:UInt64,frame currentFrame:UInt64)->Bool {
        let registration=inventory.registration
        return current>0 && currentFrame>0 && epoch==current && frame==currentFrame &&
            worldRevision==registration.worldRevision &&
            routeID==registration.routeID && routeRevision==registration.routeRevision &&
            service==identity && !offscreen.isEmpty &&
            admitted.isSubset(of:inventory.memberships) &&
            offscreen.isSubset(of:admitted) &&
            localInterest.isSubset(of:inventory.memberships) &&
            offscreen.isDisjoint(with:localInterest)
    }
}

enum V15RailServiceResidency:String,Equatable {
    case local
    case remote
    case transition
    case held
}

/// Use the same route/runtime for both resident and offscreen service.
/// Remote motion is available only for explicitly excluded, independently
/// admitted memberships and never when a player is attached. Visual
/// publication and door access require actual local receipts regardless.
struct V15RailServiceCoverage {
    let inventory:V15RailWorldInventory
    let local:V15RailWorldResidency?
    let remote:Set<V15RailWorldMembership>

    init(inventory:V15RailWorldInventory,identity:String,epoch:UInt64,frame:UInt64,
         local:V15RailWorldCoverage?,remote:V15RailRemoteCoverage?,playerAttached:Bool) {
        self.inventory=inventory
        self.local=local.map {
            .init(inventory:inventory,coverage:$0,epoch:epoch,frame:frame)
        }
        if !playerAttached,let remote,
           remote.valid(for:inventory,identity:identity,epoch:epoch,frame:frame) {
            self.remote=remote.offscreen
        } else {
            self.remote=[]
        }
    }

    private func localCovers(_ keys:Set<V15RailWorldMembership>)->Bool {
        guard let local,local.valid else { return false }
        return local.coverage.covers(keys)
    }

    func covers(_ keys:Set<V15RailWorldMembership>)->Bool {
        guard !keys.isEmpty else { return false }
        if localCovers(keys) { return true }
        // Never use abstract membership to repair a missing local
        // receipt. Only explicit offscreen keys are eligible.
        let requiredLocal=keys.subtracting(remote)
        return requiredLocal.isEmpty || localCovers(requiredLocal)
    }

    func resident(_ sample:V15RailRoute.Sample)->Bool {
        guard let keys=inventory.required(sample:sample) else { return false }
        return covers(keys)
    }

    func classify(from a:Double,to b:Double)->V15RailServiceResidency {
        guard let keys=inventory.required(from:a,to:b),covers(keys) else { return .held }
        if localCovers(keys) { return .local }
        if keys.isSubset(of:remote) { return .remote }
        return .transition
    }
}

// MARK: - Main-world service and continuous fictional passenger coordinates

/// A scheduled service is a value on the existing simulation lane, not a
/// game scene. It has no player/UI trigger and never restarts at a remote
/// platform. A terminal needs a separately authored continuation.
struct V15RailWorldService {
    let identity:String
    let inventory:V15RailWorldInventory
    private(set) var runtime:V15RailRuntime
    private(set) var lastEpoch:UInt64=0
    private(set) var lastFrame:UInt64=0
    private(set) var suspended=false
    private(set) var qualified=false
    private(set) var platformQualified=false
    private(set) var residency:V15RailServiceResidency = .held

    init(identity:String,district:V15RailDistrict,inventory:V15RailWorldInventory)throws {
        guard V15RailRoute.identity(identity),
              inventory.registration.matches(district.route) else {
            throw V15RailDistrictFault.incompatible
        }
        self.identity=identity
        self.inventory=inventory
        runtime=try .init(route:district.route,profile:district.source.vehicle)
    }

    /// Every authoritative frame is consumed at most once. A changed
    /// world epoch requires an explicit owner-level rebuild, not a reset
    /// of a train's position or a new player-triggered instance.
    @discardableResult
    mutating func advance(epoch:UInt64,frame:UInt64,seconds:Double,
                          coverage:V15RailWorldCoverage?,paused:Bool,
                          remote:V15RailRemoteCoverage?=nil,
                          playerAttached:Bool=true)->Bool {
        guard epoch>0,frame>0,seconds.isFinite,seconds>=0,
              lastEpoch==0 || lastEpoch==epoch,frame>lastFrame else { return false }
        lastEpoch=epoch
        lastFrame=frame
        suspended=paused
        let ready=V15RailServiceCoverage(inventory:inventory,identity:identity,
            epoch:epoch,frame:frame,local:coverage,remote:remote,playerAttached:playerAttached)
        // Remote and local motion share one fixed-step runtime. There
        // is no restart or teleport when streaming changes. Missing
        // authority holds motion instead of simulating a catch-up jump.
        runtime.advance(seconds:seconds,input:.init(paused:paused),resident:ready.resident)
        residency=ready.classify(from:runtime.offset-runtime.profile.span,to:runtime.offset)
        qualified=ready.local?.covers(from:runtime.offset-runtime.profile.span,to:runtime.offset)==true
        platformQualified=qualified && ready.local?.stationReady(runtime.nextStop)==true
        return true
    }

    /// Retain the exact existing simulation value over a world-journal
    /// epoch rotation. This is not a new route, train or saved player.
    /// The main-world owner must provide fresh coverage at the same
    /// revision and explicitly attest that this service generation is
    /// the one already owned by that lane. An attached rider's mobility
    /// lease is epoch-bound, so this standalone operation is forbidden
    /// until a joint player/service migration exists.
    @discardableResult
    mutating func rebindEpoch(from previous:UInt64,to next:UInt64,frame:UInt64,
                             coverage:V15RailWorldCoverage?,
                             remote:V15RailRemoteCoverage?,
                             playerAttached:Bool)->Bool {
        guard previous>0,previous==lastEpoch,next>previous,frame>0,!playerAttached else { return false }
        let ready=V15RailServiceCoverage(inventory:inventory,identity:identity,
            epoch:next,frame:frame,local:coverage,remote:remote,playerAttached:playerAttached)
        let classification=ready.classify(from:runtime.offset-runtime.profile.span,to:runtime.offset)
        guard classification != .held else { return false }
        // Deliberately preserve runtime including its fractional fixed
        // step remainder. No simulated seconds elapse on an epoch change.
        lastEpoch=next
        lastFrame=frame
        residency=classification
        qualified=classification == .local
        platformQualified=qualified && ready.local?.stationReady(runtime.nextStop)==true
        // Rebinding is a lifecycle barrier, not a resume command.
        // The next admitted ordinary frame chooses pause/resume.
        suspended=true
        return true
    }

    /// Stage an attached-service rotation without mutating the live service.
    /// A caller may publish this only together with the attached player
    /// binding and rotated mobility owner. Offscreen coverage is inadmissible.
    func stageAttachedEpoch(from previous:UInt64,to next:UInt64,frame:UInt64,
                            coverage:V15RailWorldCoverage)->Self?{
        guard suspended,qualified,previous>0,previous==lastEpoch,next>previous,
              frame>0,let old=presentation(),old.paused else{return nil}
        let ready=V15RailServiceCoverage(inventory:inventory,identity:identity,
            epoch:next,frame:frame,local:coverage,remote:nil,playerAttached:true)
        guard ready.classify(from:runtime.offset-runtime.profile.span,to:runtime.offset) == .local,
              ready.local?.covers(from:runtime.offset-runtime.profile.span,to:runtime.offset)==true
        else{return nil}
        var value=self
        value.lastEpoch=next;value.lastFrame=frame
        value.residency = .local;value.qualified=true
        value.platformQualified=ready.local?.stationReady(runtime.nextStop)==true
        value.suspended=true
        guard let fresh=value.presentation(),fresh.cars==old.cars,
              fresh.tick==old.tick,fresh.speed==old.speed,fresh.station==old.station,
              fresh.paused,!fresh.doorsOpen else{return nil}
        return value
    }

    var snapshot:V15RailSnapshot? { runtime.snapshot() }

    func presentation()->V15RailWorldServiceFrame? {
        guard lastEpoch>0,lastFrame>0,qualified,let rail=snapshot else { return nil }
        var cars=[V15RailWorldCarFrame]()
        for car in rail.cars {
            guard let frame=V15RailWorldCarFrame(car:car,registration:inventory.registration)
            else { return nil }
            cars.append(frame)
        }
        return .init(identity:identity,worldRevision:inventory.registration.worldRevision,
                     epoch:lastEpoch,frame:lastFrame,tick:rail.tick,station:rail.nextStop,
                     speed:rail.speed,doorsOpen:rail.doorsOpen && !suspended && platformQualified,
                     cars:cars,phase:rail.phase,paused:suspended)
    }
}

/// The existing game car heading is atan2(dx,-dz); forward in the cabin
/// is local -Z. Pitch is preserved, so a cabin coordinate does not drift
/// onto the ground when the game train changes elevation.
struct V15RailWorldCarFrame:Equatable {
    let index:Int
    let origin:V15RailPoint
    let heading,pitch:Double

    init?(car:V15RailCarPose,registration:V15RailWorldRegistration) {
        guard let center=registration.world(car.center.position),
              car.heading.isFinite,car.pitch.isFinite,
              abs(car.pitch)<=Double.pi/2,car.index>=0 else { return nil }
        index=car.index
        origin=center
        let h=car.heading+registration.yaw
        heading=atan2(sin(h),cos(h))
        pitch=car.pitch
    }

    func world(_ local:V15RailPoint)->V15RailPoint? {
        guard local.valid else { return nil }
        let cp=cos(pitch),sp=sin(pitch),ch=cos(heading),sh=sin(heading)
        let y=local.y*cp-local.z*sp
        let z=local.y*sp+local.z*cp
        let result=V15RailPoint(x:origin.x+local.x*ch-z*sh,
                                y:origin.y+y,z:origin.z+local.x*sh+z*ch)
        return result.valid ? result:nil
    }

    func local(_ world:V15RailPoint)->V15RailPoint? {
        guard world.valid else { return nil }
        let cp=cos(pitch),sp=sin(pitch),ch=cos(heading),sh=sin(heading)
        let x=world.x-origin.x,y=world.y-origin.y,z=world.z-origin.z
        let horizontal=x*ch+z*sh
        let longitudinal = -x*sh+z*ch
        let result=V15RailPoint(x:horizontal,y:y*cp+longitudinal*sp,
                                z:-y*sp+longitudinal*cp)
        return result.valid ? result:nil
    }
}

struct V15RailWorldServiceFrame:Equatable {
    let identity,worldRevision:String
    let epoch,frame,tick:UInt64
    let station:Int
    let speed:Double
    let doorsOpen:Bool
    let cars:[V15RailWorldCarFrame]
    let phase:V15RailPhase
    let paused:Bool

    func car(_ index:Int)->V15RailWorldCarFrame? {
        guard cars.indices.contains(index),cars[index].index==index else { return nil }
        return cars[index]
    }
}

/// An authored fictional game doorway is a bounded local portal, not a
/// seat target or a second scene. The geometry is a candidate until the
/// current scene owner supplies exact visual and contact evidence.
struct V15RailCabinPortal:Equatable {
    let id:String
    let car:Int
    let side:Int
    let plane:Double
    let longitudinal:Double
    let halfWidth:Double
    let floor:Double
    let headroom:Double

    var valid:Bool {
        V15RailRoute.identity(id) && (0..<12).contains(car) &&
        (side == -1 || side == 1) &&
        [plane,longitudinal,halfWidth,floor,headroom].allSatisfy(\.isFinite) &&
        (0.2...4).contains(plane) && abs(longitudinal)<=16 &&
        (0.2...2).contains(halfWidth) && abs(floor)<=3 &&
        (1...4).contains(headroom)
    }

    private func signed(_ p:V15RailPoint)->Double { Double(side)*p.x-plane }

    enum Direction:Equatable { case intoCabin,outOfCabin }

    /// The exact movement segment must cross the aperture in the
    /// requested direction. No distance-to-door button or snap.
    func crossing(from a:V15RailPoint,to b:V15RailPoint,
                  direction:Direction)->V15RailPoint? {
        guard valid,a.valid,b.valid,a.distance(b)<=0.75 else { return nil }
        let x=signed(a),y=signed(b)
        switch direction {
        case .intoCabin:guard x>0,y<=0 else { return nil }
        case .outOfCabin:guard x<=0,y>0 else { return nil }
        }
        let t=x/(x-y)
        guard t.isFinite,(0...1).contains(t) else { return nil }
        let hit=a.mix(b,t)
        guard abs(hit.z-longitudinal)<=halfWidth,
              hit.y>=floor-0.05,hit.y<=floor+0.12 else { return nil }
        return hit
    }
}

/// All evidence refers to the exact service frame and authored portal.
/// Scene producer must derive these from actual world/cabin collision,
/// door animation, and completed visual work; test values are synthetic.
struct V15RailCabinAccessEvidence:Equatable {
    let worldRevision,service,portal:String
    let epoch,frame:UInt64
    let station,car:Int
    let visualReady,platformContact,cabinContact,doorOpen,passageClear:Bool

    func matches(_ serviceFrame:V15RailWorldServiceFrame,
                 portal candidate:V15RailCabinPortal)->Bool {
        candidate.valid && worldRevision==serviceFrame.worldRevision &&
        service==serviceFrame.identity && portal==candidate.id &&
        epoch==serviceFrame.epoch && frame==serviceFrame.frame &&
        epoch>0 && frame>0 && station==serviceFrame.station &&
        car==candidate.car && serviceFrame.speed==0 && serviceFrame.doorsOpen &&
        visualReady && platformContact && cabinContact && doorOpen && passageClear
    }
}

/// Pose proposals only: the main-world simulation owner must atomically
/// commit a proposal with its existing player and mobility lease. This
/// code neither claims that lease nor moves a second player.
enum V15RailPassengerCoordinate:Equatable {
    case world(V15RailPoint)
    case cabin(service:String,car:Int,local:V15RailPoint)

    func world(in frame:V15RailWorldServiceFrame)->V15RailPoint? {
        switch self {
        case .world(let point):return point.valid ? point:nil
        case .cabin(let service,let car,let local):
            guard service==frame.identity else { return nil }
            return frame.car(car)?.world(local)
        }
    }
}

struct V15RailPassengerTransfer:Equatable {
    let epoch,frame:UInt64
    let service,portal:String
    let before,after:V15RailPassengerCoordinate
    let worldBefore,worldAfter,threshold:V15RailPoint
}

enum V15RailWalkThrough {
    static func board(from before:V15RailPoint,to after:V15RailPoint,
                      service:V15RailWorldServiceFrame,portal:V15RailCabinPortal,
                      evidence:V15RailCabinAccessEvidence)->V15RailPassengerTransfer? {
        guard evidence.matches(service,portal:portal),
              let car=service.car(portal.car),
              let a=car.local(before),let b=car.local(after),
              let hit=portal.crossing(from:a,to:b,direction:.intoCabin),
              let threshold=car.world(hit),let roundtrip=car.world(b),
              roundtrip.distance(after)<0.001 else { return nil }
        return .init(epoch:service.epoch,frame:service.frame,service:service.identity,
                     portal:portal.id,before:.world(before),
                     after:.cabin(service:service.identity,car:portal.car,local:b),
                     worldBefore:before,worldAfter:after,threshold:threshold)
    }

    static func exit(from before:V15RailPassengerCoordinate,to after:V15RailPoint,
                     service:V15RailWorldServiceFrame,portal:V15RailCabinPortal,
                     evidence:V15RailCabinAccessEvidence)->V15RailPassengerTransfer? {
        guard evidence.matches(service,portal:portal),
              case .cabin(let identity,let index,let a)=before,
              identity==service.identity,index==portal.car,
              let car=service.car(index),
              let hit=portal.crossing(from:a,to:after,direction:.outOfCabin),
              let old=car.world(a),let next=car.world(after),let threshold=car.world(hit)
        else { return nil }
        return .init(epoch:service.epoch,frame:service.frame,service:identity,
                     portal:portal.id,before:before,after:.world(next),
                     worldBefore:old,worldAfter:next,threshold:threshold)
    }
}


/// Candidate walkable cabin envelope supplied by the authored model's
/// collision producer, not inferred from a render bounding box. The
/// callback tests actual qualified cabin floor/obstacle geometry.
struct V15RailCabinWalkEnvelope:Equatable {
    let car:Int
    let minimum,maximum:V15RailPoint
    let floorTolerance:Double

    var valid:Bool {
        (0..<12).contains(car) && minimum.valid && maximum.valid &&
        minimum.x<maximum.x && minimum.y<=maximum.y && minimum.z<maximum.z &&
        maximum.x-minimum.x<=8 && maximum.y-minimum.y<=4 &&
        maximum.z-minimum.z<=32 && floorTolerance.isFinite &&
        (0...0.2).contains(floorTolerance)
    }

    func contains(_ point:V15RailPoint)->Bool {
        valid && point.valid &&
        point.x>=minimum.x && point.x<=maximum.x &&
        point.y>=minimum.y-floorTolerance && point.y<=maximum.y+floorTolerance &&
        point.z>=minimum.z && point.z<=maximum.z
    }

    /// Deterministic bounded swept probes avoid accepting an endpoint on
    /// the far side of an obstacle. The caller owns the actual capsule
    /// collision policy and floor evidence. Failure changes no state.
    func sweep(from a:V15RailPoint,to b:V15RailPoint,
               contact:(V15RailPoint)->Bool)->Bool {
        guard contains(a),contains(b) else { return false }
        let distance=a.distance(b)
        guard distance<=0.75 else { return false }
        let count=max(1,Int(ceil(distance/0.05)))
        guard count<=16 else { return false }
        for i in 0...count {
            let point=a.mix(b,Double(i)/Double(count))
            guard contains(point),contact(point) else { return false }
        }
        return true
    }
}

struct V15RailCabinWalkReceipt:Equatable {
    let worldRevision,service:String
    let epoch,frame:UInt64
    let car:Int
    let visualReady,contactReady:Bool

    func matches(_ current:V15RailWorldServiceFrame,car index:Int)->Bool {
        worldRevision==current.worldRevision && service==current.identity &&
        epoch==current.epoch && frame==current.frame && epoch>0 && frame>0 &&
        car==index && visualReady && contactReady && !current.paused
    }
}

struct V15RailCabinWalkProposal:Equatable {
    let before,after:V15RailPassengerCoordinate
    let previousWorld,nextWorld:V15RailPoint
    let epoch,frame:UInt64
}

/// Within-car motion does not need an open door or a stopped train.
/// World displacement from the train itself is separate from the
/// player's bounded local step. Commit only on the existing owner lane.
enum V15RailCabinWalking {
    static func step(from before:V15RailPassengerCoordinate,to local:V15RailPoint,
                     in service:V15RailWorldServiceFrame,
                     envelope:V15RailCabinWalkEnvelope,
                     receipt:V15RailCabinWalkReceipt,
                     contact:(V15RailPoint)->Bool)->V15RailCabinWalkProposal? {
        guard case .cabin(let id,let index,let old)=before,
              id==service.identity,index==envelope.car,
              receipt.matches(service,car:index),
              let frame=service.car(index),
              envelope.sweep(from:old,to:local,contact:contact),
              let previous=frame.world(old),let next=frame.world(local)
        else { return nil }
        return .init(before:before,after:.cabin(service:id,car:index,local:local),
                     previousWorld:previous,nextWorld:next,
                     epoch:service.epoch,frame:service.frame)
    }
}

/// Main-world camera position can be transported with its existing
/// player in a cabin frame without switching to a separate rail camera.
/// Convert the view direction by transforming two points; preserve the
/// local camera offset and orientation across car motion.
struct V15RailCabinView:Equatable {
    let eye,target:V15RailPoint

    func mapped(by frame:V15RailWorldCarFrame)->Self? {
        guard eye.valid,target.valid,eye.distance(target)>0.001,
              let a=frame.world(eye),let b=frame.world(target)
        else { return nil }
        return .init(eye:a,target:b)
    }

    func unmapped(by frame:V15RailWorldCarFrame)->Self? {
        guard eye.valid,target.valid,eye.distance(target)>0.001,
              let a=frame.local(eye),let b=frame.local(target)
        else { return nil }
        return .init(eye:a,target:b)
    }
}
