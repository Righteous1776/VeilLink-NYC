import Foundation

// Isolated fictional railway runtime. No inferred real-world track, tunnel,
// station or operating data. A track elevation is an independent 3D authority.
struct V15RailPoint: Codable, Equatable {
    let x,y,z:Double
    var valid:Bool{
        [x,y,z].allSatisfy{$0.isFinite} && abs(x)<=1_000_000 &&
        abs(z)<=1_000_000 && abs(y)<=10_000
    }
    func distance(_ other:Self)->Double{
        hypot(hypot(x-other.x,z-other.z),y-other.y)
    }
    func horizontal(_ other:Self)->Double{hypot(x-other.x,z-other.z)}
    func mix(_ other:Self,_ t:Double)->Self{
        .init(x:x+(other.x-x)*t,y:y+(other.y-y)*t,z:z+(other.z-z)*t)
    }
}
enum V15RailLayer:String,Codable {
    case surface, elevated, tunnel
}
struct V15RailSegment:Codable,Equatable{
    let id:String
    let layer:V15RailLayer
    let authority:String
    let points:[V15RailPoint]
}
struct V15RailStop:Codable,Equatable{
    let id:String
    let offset:Double
    let dwellTicks:Int
}
struct V15RailRouteSource:Codable,Equatable{
    let schema:Int
    let id:String
    let revision:String
    let segments:[V15RailSegment]
    let stops:[V15RailStop]
}
enum V15RailFault:Error,Equatable{
    case invalidIdentity, invalidSchema, capacity, invalidGeometry
    case discontinuity, invalidStation, invalidProfile, invalidCheckpoint
    case notResident
}
struct V15RailRoute{
    struct Sample:Equatable{
        let position:V15RailPoint
        let heading,pitch:Double
        let layer:V15RailLayer
        let segment:String
        let offset:Double
    }
    private struct Span{
        let a,b:V15RailPoint
        let start,end:Double
        let layer:V15RailLayer
        let segment:String
        let heading,pitch:Double
    }
    let id,revision:String
    let stops:[V15RailStop]
    let length:Double
    private let spans:[Span]
    static let maxSegments=1024,maxPoints=32_768,maxStops=128
    static func identity(_ value:String)->Bool{
        !value.isEmpty && value.utf8.count<=96 &&
        value.utf8.allSatisfy{(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45||$0==95||$0==46}
    }
    init(_ source:V15RailRouteSource)throws{
        guard source.schema==1 else{throw V15RailFault.invalidSchema}
        guard Self.identity(source.id),Self.identity(source.revision) else{throw V15RailFault.invalidIdentity}
        guard !source.segments.isEmpty,source.segments.count<=Self.maxSegments,
              source.stops.count>=2,source.stops.count<=Self.maxStops else{throw V15RailFault.capacity}
        var total=0,offset=0.0
        var built=[Span]()
        var ids=Set<String>()
        var previous:V15RailPoint?
        var previousHeading:Double?
        for segment in source.segments{
            guard Self.identity(segment.id),Self.identity(segment.authority),ids.insert(segment.id).inserted else{throw V15RailFault.invalidIdentity}
            guard segment.points.count>=2,segment.points.count<=Self.maxPoints-total else{throw V15RailFault.capacity}
            total+=segment.points.count
            guard segment.points.allSatisfy(\.valid) else{throw V15RailFault.invalidGeometry}
            if let previous,previous.distance(segment.points[0])>0.001{throw V15RailFault.discontinuity}
            for i in 1..<segment.points.count{
                let a=segment.points[i-1],b=segment.points[i]
                let distance=a.distance(b),horizontal=a.horizontal(b)
                guard distance.isFinite,(0.05...256).contains(distance),horizontal>=0.05,
                      abs(b.y-a.y)/horizontal<=0.25 else{throw V15RailFault.invalidGeometry}
                let heading=atan2(b.x-a.x,-(b.z-a.z))
                let pitch=atan2(b.y-a.y,horizontal)
                if let old=previousHeading{
                    let change=atan2(sin(heading-old),cos(heading-old))
                    guard abs(change)<=Double.pi/3 else{throw V15RailFault.discontinuity}
                }
                built.append(.init(a:a,b:b,start:offset,end:offset+distance,
                    layer:segment.layer,segment:segment.id,heading:heading,pitch:pitch))
                offset+=distance
                previousHeading=heading
                guard offset<=500_000 else{throw V15RailFault.capacity}
            }
            previous=segment.points.last
        }
        var last = -Double.infinity
        var stopIDs=Set<String>()
        for stop in source.stops{
            guard Self.identity(stop.id),stopIDs.insert(stop.id).inserted,stop.offset.isFinite,
                  stop.offset>=0,stop.offset<=offset,stop.offset-last>=1,
                  (1...3600).contains(stop.dwellTicks) else{throw V15RailFault.invalidStation}
            last=stop.offset
        }
        guard let first=source.stops.first,let final=source.stops.last,
              first.offset>=1,offset-final.offset>=1 else{throw V15RailFault.invalidStation}
        id=source.id;revision=source.revision;stops=source.stops
        length=offset;spans=built
    }
    func sample(_ offset:Double)->Sample?{
        guard offset.isFinite,offset>=0,offset<=length else{return nil}
        var lo=0,hi=spans.count-1
        while lo<hi{
            let m=(lo+hi)/2
            if spans[m].end<offset{lo=m+1}else{hi=m}
        }
        let s=spans[lo]
        let t=max(0,min(1,(offset-s.start)/(s.end-s.start)))
        return .init(position:s.a.mix(s.b,t),heading:s.heading,pitch:s.pitch,
                     layer:s.layer,segment:s.segment,offset:offset)
    }
    // Bounded span traversal prevents a long frame jumping over an unloaded
    // rail segment. All samples represent rail authority, never DEM fallback.
    func covered(from a:Double,to b:Double,limit:Int=128,resident:(Sample)->Bool)->Bool{
        guard a.isFinite,b.isFinite,limit>0,limit<=1024,
              a>=0,b>=0,a<=length,b<=length else{return false}
        let count=max(1,Int(ceil(abs(b-a)/0.5)))
        guard count<=limit else{return false}
        let lower=min(a,b),upper=max(a,b)
        // Preserve the original half-metre probes, and independently
        // witness every touched span, including very short layer seams.
        for i in 0...count{
            guard let point=sample(a+(b-a)*Double(i)/Double(count)),resident(point) else{return false}
        }
        var low=0,high=spans.count-1
        while low<high{
            let middle=(low+high)/2
            if spans[middle].end<lower{low=middle+1}else{high=middle}
        }
        var witnesses=0
        for i in low..<spans.count{
            let span=spans[i]
            if span.start>upper{break}
            guard witnesses<limit else{return false}
            witnesses+=1
            let left=max(lower,span.start),right=min(upper,span.end)
            let offset=(left+right)*0.5
            let ratio=max(0,min(1,(offset-span.start)/(span.end-span.start)))
            let point=Sample(position:span.a.mix(span.b,ratio),heading:span.heading,pitch:span.pitch,
                             layer:span.layer,segment:span.segment,offset:offset)
            guard resident(point) else{return false}
        }
        return witnesses>0
    }
}
struct V15RailVehicleProfile:Codable,Equatable{
    let id:String
    let cars:Int
    let carLength:Double
    let gap:Double
    let maximumSpeed:Double
    let acceleration:Double
    let braking:Double
    var span:Double{Double(cars)*carLength+Double(max(0,cars-1))*gap}
    var valid:Bool{
        V15RailRoute.identity(id) && (1...12).contains(cars) &&
        [carLength,gap,maximumSpeed,acceleration,braking].allSatisfy{$0.isFinite} &&
        (4...32).contains(carLength) && (0...2).contains(gap) &&
        (1...35).contains(maximumSpeed) && (0.1...5).contains(acceleration) &&
        (0.1...8).contains(braking) && span<=400
    }
    static let shuttle=Self(id:"fictional-shuttle",cars:2,carLength:12,gap:0.5,
                            maximumSpeed:12,acceleration:1.5,braking:2)
}
enum V15RailPhase:String,Codable{
    case dwelling, moving, held, finished
}
struct V15RailInput:Equatable{
    var throttle=0.0
    var brake=0.0
    var automatic=true
    var paused=false
    var clean:Self{
        .init(throttle:throttle.isFinite ? min(1,max(0,throttle)):0,
              brake:brake.isFinite ? min(1,max(0,brake)):1,
              automatic:automatic,paused:paused)
    }
}
struct V15RailCheckpoint:Codable,Equatable{
    let schema:Int
    let route,revision,profile:String
    let offset,speed:Double
    let nextStop,dwell:Int
    let tick:UInt64
    let phase:V15RailPhase
}
struct V15RailCarPose:Equatable{
    let index:Int
    let center:V15RailRoute.Sample
    let front,rear:V15RailPoint
    let heading,pitch:Double
}
struct V15RailSnapshot:Equatable{
    let tick:UInt64
    let offset,speed:Double
    let phase:V15RailPhase
    let nextStop:Int
    let dwellRemaining:Int
    let doorsOpen:Bool
    let cars:[V15RailCarPose]
    let distanceToStop:Double?
}
// Fixed-step single-owner game simulation. A consist advances only when its
// complete occupied interval is resident. No world-space teleport or claim
// of physical integration with the NYC road engine.
struct V15RailRuntime{
    static let step=1.0/60.0
    let route:V15RailRoute
    let profile:V15RailVehicleProfile
    private(set) var offset:Double
    private(set) var speed=0.0
    private(set) var nextStop=0
    private(set) var dwell:Int
    private(set) var tick:UInt64=0
    private(set) var phase:V15RailPhase = .dwelling
    private var accumulator=0.0

    init(route:V15RailRoute,profile:V15RailVehicleProfile)throws{
        guard profile.valid else{throw V15RailFault.invalidProfile}
        guard let first=route.stops.first,first.offset>=profile.span,
              route.stops.allSatisfy({$0.offset>=profile.span && $0.offset<=route.length}) else{throw V15RailFault.invalidStation}
        self.route=route;self.profile=profile;offset=first.offset;dwell=first.dwellTicks
    }
    func currentCoverage(resident:(V15RailRoute.Sample)->Bool)->Bool{
        occupied(offset,resident:resident)
    }
    private func occupied(_ front:Double,resident:(V15RailRoute.Sample)->Bool)->Bool{
        // One sample per metre along the entire consist, with a bounded count.
        // Source spans may change layer independently within a consist.
        route.covered(from:front-profile.span,to:front,limit:1024,resident:resident)
    }
    mutating func advance(seconds:Double,input:V15RailInput,resident:(V15RailRoute.Sample)->Bool){
        guard seconds.isFinite,seconds>=0 else{return}
        // A zero-duration lifecycle sample still closes the fractional
        // clock. A later resume must not consume pre-pause time.
        if input.paused{accumulator=0;return}
        guard seconds>0 else{return}
        guard phase != .finished else{accumulator=0;return}
        accumulator+=min(seconds,0.1)
        let command=input.clean
        for _ in 0..<6{
            guard accumulator>=Self.step-1e-12 else{break}
            accumulator=max(0,accumulator-Self.step)
            advanceOne(command,resident:resident)
        }
    }
    private mutating func advanceOne(_ input:V15RailInput,resident:(V15RailRoute.Sample)->Bool){
        guard phase != .finished,tick<UInt64.max else{return}
        tick+=1
        guard occupied(offset,resident:resident) else{speed=0;phase = .held;return}
        if dwell>0{
            phase = .dwelling;speed=0;dwell-=1
            if dwell==0{
                if nextStop==route.stops.count-1{phase = .finished}
                else{nextStop+=1;phase = .moving}
            }
            return
        }
        guard route.stops.indices.contains(nextStop) else{speed=0;phase = .finished;return}
        let target=route.stops[nextStop].offset
        let remaining=max(0,target-offset)
        if remaining<=1e-8{
            offset=target;speed=0;dwell=route.stops[nextStop].dwellTicks;phase = .dwelling;return
        }
        phase = .moving
        // Bounded fictional game response and exact station clamp. Manual
        // input can pause travel; it cannot pass the designated stop.
        let desired=input.automatic ? min(profile.maximumSpeed,max(0.3,sqrt(2*profile.braking*remaining))):profile.maximumSpeed*input.throttle
        let targetSpeed=desired*(1-input.brake)
        let change=max(-profile.braking*Self.step,min(profile.acceleration*Self.step,targetSpeed-speed))
        let candidateSpeed=max(0,min(profile.maximumSpeed,speed+change))
        let next=min(target,offset+candidateSpeed*Self.step)
        guard route.covered(from:offset,to:next,resident:resident),
              occupied(next,resident:resident) else{speed=0;phase = .held;return}
        offset=next;speed=candidateSpeed
        if offset>=target-1e-8{
            offset=target;speed=0;dwell=route.stops[nextStop].dwellTicks;phase = .dwelling
        }
    }
    func snapshot()->V15RailSnapshot?{
        var cars=[V15RailCarPose]()
        cars.reserveCapacity(profile.cars)
        for i in 0..<profile.cars{
            let frontOffset=offset-Double(i)*(profile.carLength+profile.gap)
            let rearOffset=frontOffset-profile.carLength
            guard let f=route.sample(frontOffset),let b=route.sample(rearOffset),
                  let center=route.sample((frontOffset+rearOffset)/2) else{return nil}
            let dx=f.position.x-b.position.x,dz=f.position.z-b.position.z
            let horizontal=hypot(dx,dz)
            guard horizontal>0.01 else{return nil}
            cars.append(.init(index:i,center:center,front:f.position,rear:b.position,
                              heading:atan2(dx,-dz),pitch:atan2(f.position.y-b.position.y,horizontal)))
        }
        return .init(tick:tick,offset:offset,speed:speed,phase:phase,nextStop:nextStop,
                     dwellRemaining:dwell,doorsOpen:phase == .dwelling && dwell>0 && speed==0,
                     cars:cars,distanceToStop:route.stops.indices.contains(nextStop) ? max(0,route.stops[nextStop].offset-offset):nil)
    }
    var checkpoint:V15RailCheckpoint{
        .init(schema:1,route:route.id,revision:route.revision,profile:profile.id,
              offset:offset,speed:speed,nextStop:nextStop,dwell:dwell,tick:tick,phase:phase)
    }
    mutating func restore(_ value:V15RailCheckpoint,resident:(V15RailRoute.Sample)->Bool)throws{
        guard value.schema==1,value.route==route.id,value.revision==route.revision,value.profile==profile.id,
              value.offset.isFinite,value.speed.isFinite,value.offset>=profile.span,value.offset<=route.length,
              value.speed>=0,value.speed<=profile.maximumSpeed,route.stops.indices.contains(value.nextStop),
              value.dwell>=0,value.dwell<=route.stops[value.nextStop].dwellTicks,
              value.tick<UInt64.max else{throw V15RailFault.invalidCheckpoint}
        let destination=route.stops[value.nextStop].offset
        let minimum=value.nextStop>0 ? route.stops[value.nextStop-1].offset:route.stops[0].offset
        guard value.offset>=minimum,value.offset<=destination else{throw V15RailFault.invalidCheckpoint}
        switch value.phase{
        case .dwelling:
            guard value.speed==0,value.dwell>0,abs(value.offset-destination)<1e-8 else{throw V15RailFault.invalidCheckpoint}
        case .moving:
            guard value.dwell==0,value.nextStop>0,value.offset<destination else{throw V15RailFault.invalidCheckpoint}
        case .held:
            guard value.speed==0,value.dwell==0 || abs(value.offset-destination)<1e-8 else{throw V15RailFault.invalidCheckpoint}
        case .finished:
            guard value.nextStop==route.stops.count-1,value.speed==0,value.dwell==0,
                  abs(value.offset-destination)<1e-8 else{throw V15RailFault.invalidCheckpoint}
        }
        guard occupied(value.offset,resident:resident) else{throw V15RailFault.notResident}
        offset=value.offset;speed=value.speed;nextStop=value.nextStop;dwell=value.dwell
        tick=value.tick;phase=value.phase;accumulator=0
    }
}
