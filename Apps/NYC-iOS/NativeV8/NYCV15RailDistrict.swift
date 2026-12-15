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
