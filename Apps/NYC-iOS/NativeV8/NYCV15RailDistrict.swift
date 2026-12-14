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
