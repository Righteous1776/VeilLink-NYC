import Foundation

struct V15RailGameSave:Codable,Equatable {
    let schema:Int
    let route:V15RailCheckpoint
    let passenger:V15RailPassengerState
    let camera:V15RailCameraMode
    let automatic:Bool
    var travelLedger:V15RailTravelLedger? = nil
}
struct V15RailGameFrame:Equatable {
    let rail:V15RailSnapshot
    let passenger:V15RailPassengerState
    let camera:V15RailCameraMode
    let automatic:Bool
    let paused:Bool
    let action:V15RailPassengerAction
    let ready:Bool
    let trip:V15RailTripReport
}
struct V15RailGame {
    let district:V15RailDistrict
    private(set) var runtime:V15RailRuntime
    private(set) var journey:V15RailJourneyState
    private(set) var ledger:V15RailTravelLedger
    private(set) var feedback:V15RailInteractionFeedback?
    private(set) var visibleSections:Set<String>
    private(set) var automatic=true
    private(set) var paused=false
    private var throttle=0.0
    private var brake=0.0
    init(district:V15RailDistrict)throws {
        self.district=district
        runtime=try V15RailRuntime(route:district.route,profile:district.source.vehicle)
        journey=V15RailJourneyState(stations:district.platforms.count)
        ledger=V15RailTravelLedger(route:district.route)
        visibleSections=Set(district.sections)
    }
    var coverageReady:Bool{
        let district=self.district
        let visible=visibleSections
        return runtime.currentCoverage{district.resident($0) && visible.contains($0.segment)}
    }
    mutating func updateVisibility(_ sections:Set<String>){
        visibleSections=sections.intersection(district.sections)
    }
    var frame:V15RailGameFrame? {
        guard let rail=runtime.snapshot() else { return nil }
        let ready=coverageReady
        return .init(rail:rail,passenger:journey.passenger,camera:journey.camera,
                     automatic:automatic,paused:paused,action:ready ? journey.available(rail):.none,
                     ready:ready,
                     trip:V15RailTripReport.make(district:district,rail:rail,passenger:journey.passenger,
                                                 ledger:ledger,feedback:feedback,coverageReady:ready))
    }
    var save:V15RailGameSave {
        .init(schema:1,route:runtime.checkpoint,passenger:journey.passenger,
              camera:journey.camera,automatic:automatic,travelLedger:ledger)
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
        guard !paused,let rail=runtime.snapshot() else {
            feedback = .paused
            return false
        }
        guard coverageReady else{feedback = .unavailableScene;return false}
        let action=journey.available(rail)
        guard action != .none else{
            feedback = .notAtPlatform
            return false
        }
        var candidate=journey
        var journal=ledger
        guard candidate.interact(rail) else{return false}
        if action == .board {
            guard journal.begin(passenger:candidate.passenger,rail:rail,route:district.route) else{
                feedback = .incompatible
                return false
            }
            feedback = .boarded
        }else{
            guard journal.finish(passenger:candidate.passenger,rail:rail,route:district.route) else{
                feedback = .incompatible
                return false
            }
            feedback = .arrived
        }
        journey=candidate
        ledger=journal
        return true
    }
    mutating func prepareNextRide(_ destination:Int)->Bool{
        guard !paused,let rail=runtime.snapshot() else{
            feedback = .paused
            return false
        }
        guard coverageReady else{feedback = .unavailableScene;return false}
        var candidate=journey
        guard ledger.active==nil,
              candidate.prepareNextRide(destination:destination,frame:rail,
                                        stations:district.platforms.count) else{
            feedback = .notAtPlatform
            return false
        }
        journey=candidate
        feedback = .nextRide
        release()
        return true
    }
    mutating func selectCar(_ index:Int)->Bool{
        guard !paused,coverageReady,journey.selectCar(index,cars:district.source.vehicle.cars) else{return false}
        return true
    }
    mutating func advance(_ seconds:Double,visibleSections:Set<String>) {
        updateVisibility(visibleSections)
        let district=self.district
        let input=V15RailInput(throttle:throttle,brake:brake,automatic:automatic,paused:paused)
        // A pending player action never masks unavailable track data.
        if coverageReady,let rail=runtime.snapshot(),journey.available(rail) != .none { return }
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
        let nextLedger=try save.travelLedger ?? V15RailTravelLedger.migrating(
            passenger:save.passenger,rail:frame,route:district.route)
        guard nextLedger.valid(route:district.route,passenger:save.passenger,rail:frame) else{
            throw V15RailDistrictFault.incompatible
        }
        runtime=next
        journey=nextJourney
        ledger=nextLedger
        updateVisibility(visibleSections)
        feedback=nil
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
        let metadata:URLResourceValues
        do{
            var fresh=URL(fileURLWithPath:url.path)
            fresh.removeAllCachedResourceValues()
            metadata=try fresh.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        }catch{
            if !FileManager.default.fileExists(atPath:url.path){
                // A dangling symbolic link is not an empty save slot.
                if (try? FileManager.default.destinationOfSymbolicLink(atPath:url.path)) != nil{
                    throw V15RailSaveFault.protected
                }
                return nil
            }
            throw error
        }
        guard metadata.isRegularFile==true,metadata.isSymbolicLink != true,
              let size=metadata.fileSize,size>0 else{throw V15RailSaveFault.invalid}
        guard size<=Self.maxBytes else{throw V15RailSaveFault.tooLarge}
        let data=try Data(contentsOf:url)
        guard data.count==size else{throw V15RailSaveFault.invalid}
        return try Self.decode(data)
    }
    func write(_ value:V15RailGameSave)throws {
        // Do not overwrite an incompatible or unreadable existing file.
        do{
            if let old=try load(){
                guard old.route.route==value.route.route,
                      old.route.revision==value.route.revision,
                      old.route.profile==value.route.profile,
                      value.route.tick>=old.route.tick,
                      value.passenger.rides>=old.passenger.rides else{
                    throw V15RailSaveFault.protected
                }
            }
        }catch{throw V15RailSaveFault.protected}
        let data=try Self.encode(value)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
        let fresh=V15RailGameStore(url:URL(fileURLWithPath:url.path))
        guard try fresh.load()==value else{throw V15RailSaveFault.invalid}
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
            let selected=game.rail.cars.first(where:{$0.index==game.passenger.car})?.center ?? sample
            return .init(position:relative(selected,right:0,up:2.1,back:-3),
                         target:relative(selected,right:0,up:2.0,back:-24),fieldOfView:72)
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


// MARK: - Offline passenger journey receipts

enum V15RailInteractionFeedback:String,Equatable {
    case paused
    case notAtPlatform
    case incompatible
    case unavailableScene
    case boarded
    case arrived
    case nextRide
}

/// This ledger records only actual fictional-district interactions.
/// It has no fare, reward, or effect on the main-world player profile.
struct V15RailTravelLedger:Codable,Equatable {
    struct Boarding:Codable,Equatable {
        let origin:Int
        let destination:Int
        let tick:UInt64
        let offset:Double

        func valid(route:V15RailRoute)->Bool {
            route.stops.indices.contains(origin) &&
            route.stops.indices.contains(destination) &&
            destination>origin &&
            offset.isFinite &&
            abs(offset-route.stops[origin].offset)<1e-8
        }
    }
    struct Ride:Codable,Equatable,Identifiable {
        let id:Int
        let origin:Int
        let destination:Int
        let boarded:UInt64
        let arrived:UInt64
        let distance:Double

        var elapsed:Double {
            guard arrived>=boarded else{return 0}
            return Double(arrived-boarded)*V15RailRuntime.step
        }

        func valid(route:V15RailRoute)->Bool {
            guard id>0,
                  route.stops.indices.contains(origin),
                  route.stops.indices.contains(destination),
                  origin<destination,arrived>=boarded,
                  distance.isFinite,distance>0 else{return false}
            return abs(distance-(route.stops[destination].offset-route.stops[origin].offset))<1e-8
        }
    }
    static let historyLimit=16
    static let maximumRides=10000
    let schema:Int
    let route:String
    let revision:String
    private(set) var legacyRides:Int
    private(set) var completed:Int
    private(set) var measuredMeters:Double
    private(set) var records:[Ride]
    private(set) var active:Boarding?

    init(route:V15RailRoute){
        schema=1
        self.route=route.id
        revision=route.revision
        legacyRides=0
        completed=0
        measuredMeters=0
        records=[]
    }

    var totalRides:Int {legacyRides+completed}

    static func migrating(passenger:V15RailPassengerState,rail:V15RailSnapshot,
                          route:V15RailRoute)throws->Self{
        var result=Self(route:route)
        result.legacyRides=passenger.rides
        if passenger.phase == .aboard {
            guard let tick=passenger.boardedTick,route.stops.indices.contains(passenger.station) else{
                throw V15RailDistrictFault.incompatible
            }
            result.active = .init(origin:passenger.station,destination:passenger.destination,
                                  tick:tick,offset:route.stops[passenger.station].offset)
        }
        guard result.valid(route:route,passenger:passenger,rail:rail) else{
            throw V15RailDistrictFault.incompatible
        }
        return result
    }

    private func identityValid(_ value:V15RailRoute)->Bool {
        schema==1 && route==value.id && revision==value.revision &&
        (0...Self.maximumRides).contains(legacyRides) &&
        (0...Self.maximumRides-legacyRides).contains(completed) &&
        measuredMeters.isFinite && measuredMeters>=0 &&
        measuredMeters<=Double(completed)*value.length+1e-8
    }

    func valid(route value:V15RailRoute,passenger:V15RailPassengerState,
               rail:V15RailSnapshot)->Bool {
        guard identityValid(value),passenger.rides==totalRides,
              records.count==min(completed,Self.historyLimit),
              records.allSatisfy({$0.valid(route:value) && $0.arrived<=rail.tick}),
              (completed==0 ? measuredMeters==0 : measuredMeters>0) else{return false}
        let firstID=completed-records.count+1
        for (i,record) in records.enumerated(){
            guard record.id==firstID+i else{return false}
            if i>0 {
                let previous=records[i-1]
                guard previous.destination==record.origin,
                      previous.arrived<=record.boarded else{return false}
            }
        }
        let recordedMeters=records.reduce(0){$0+$1.distance}
        guard measuredMeters>=recordedMeters-1e-8 else{return false}
        if completed<=Self.historyLimit && abs(measuredMeters-recordedMeters)>1e-8{return false}

        switch passenger.phase{
        case .platform:
            guard active==nil else{return false}
            if let last=records.last,passenger.station != last.destination{return false}
        case .aboard:
            guard let active,active.valid(route:value),active.tick<=rail.tick,
                  active.origin==passenger.station,active.destination==passenger.destination,
                  passenger.boardedTick==active.tick,rail.offset>=active.offset,
                  rail.offset<=value.stops[active.destination].offset else{return false}
            if let last=records.last,
               last.destination != active.origin || last.arrived>active.tick{return false}
        case .complete:
            guard active==nil else{return false}
            if let last=records.last{
                guard passenger.station==last.destination,
                      passenger.destination==last.destination,
                      passenger.completedTick==last.arrived,
                      passenger.boardedTick==last.boarded else{return false}
            }
        }
        return true
    }

    mutating func begin(passenger:V15RailPassengerState,rail:V15RailSnapshot,
                        route value:V15RailRoute)->Bool {
        guard identityValid(value),active==nil,totalRides<Self.maximumRides,
              passenger.phase == .aboard,passenger.rides==totalRides,
              rail.doorsOpen,rail.speed==0,rail.nextStop==passenger.station,
              passenger.boardedTick==rail.tick else{return false}
        let boarding=Boarding(origin:passenger.station,destination:passenger.destination,
                              tick:rail.tick,offset:rail.offset)
        guard boarding.valid(route:value) else{return false}
        var candidate=self
        candidate.active=boarding
        guard candidate.valid(route:value,passenger:passenger,rail:rail) else{return false}
        self=candidate
        return true
    }

    mutating func finish(passenger:V15RailPassengerState,rail:V15RailSnapshot,
                         route value:V15RailRoute)->Bool {
        guard identityValid(value),let active,active.valid(route:value),
              passenger.phase == .complete,passenger.rides==totalRides+1,
              passenger.station==active.destination,passenger.destination==active.destination,
              passenger.boardedTick==active.tick,passenger.completedTick==rail.tick,
              rail.doorsOpen,rail.speed==0,rail.nextStop==active.destination,
              abs(rail.offset-value.stops[active.destination].offset)<1e-8,
              rail.tick>=active.tick,totalRides<Self.maximumRides else{return false}
        let record=Ride(id:completed+1,origin:active.origin,destination:active.destination,
                        boarded:active.tick,arrived:rail.tick,distance:rail.offset-active.offset)
        guard record.valid(route:value) else{return false}
        var candidate=self
        candidate.completed+=1
        candidate.measuredMeters+=record.distance
        candidate.records.append(record)
        if candidate.records.count>Self.historyLimit{
            candidate.records.removeFirst(candidate.records.count-Self.historyLimit)
        }
        candidate.active=nil
        guard candidate.valid(route:value,passenger:passenger,rail:rail) else{return false}
        self=candidate
        return true
    }
}

/// UI projection of the current service and actual passenger receipts.
/// A station is passed only according to authoritative route progress,
/// never because of a UI tap, estimated speed or wall-clock time.
struct V15RailTripReport:Equatable {
    enum StationStage:String,Equatable {
        case passed
        case current
        case upcoming
    }
    struct Station:Equatable,Identifiable {
        let id:Int
        let title:String
        let chinese:String
        let stage:StationStage
        let layer:V15RailLayer
        let distance:Double
        let selected:Bool
        let boarding:Bool
        let exit:Bool
    }
    struct Section:Equatable,Identifiable {
        let id:String
        let layer:V15RailLayer
        let start:Double
        let end:Double
        let occupied:Bool
        let progress:Double
    }
    let route:String
    let revision:String
    let stations:[Station]
    let sections:[Section]
    let distanceTravelled:Double
    let distanceRemaining:Double?
    let passengerProgress:Double?
    let routeProgress:Double
    let currentCar:Int
    let carCount:Int
    let totalRides:Int
    let verifiedRides:Int
    let legacyRides:Int
    let measuredMeters:Double
    let recentRides:[V15RailTravelLedger.Ride]
    let nextDestinations:[Int]
    let feedback:V15RailInteractionFeedback?

    static func make(district:V15RailDistrict,rail:V15RailSnapshot,
                     passenger:V15RailPassengerState,ledger:V15RailTravelLedger,
                     feedback:V15RailInteractionFeedback?,coverageReady:Bool=true)->Self {
        let route=district.route
        let first=route.stops.first?.offset ?? 0
        let last=route.stops.last?.offset ?? route.length
        let serviceSpan=max(1,last-first)
        let serviceProgress=max(0,min(1,(rail.offset-first)/serviceSpan))
        let atPlatform=coverageReady && rail.doorsOpen && rail.speed==0
        let rows=district.platforms.enumerated().map{index,platform in
            let stage:StationStage
            if index<rail.nextStop || (rail.phase == .finished && index==rail.nextStop){
                stage = .passed
            }else if index==rail.nextStop && atPlatform{
                stage = .current
            }else{
                stage = .upcoming
            }
            return Station(id:index,title:platform.info.title,chinese:platform.info.chinese,
                           stage:stage,layer:platform.center.layer,
                           distance:platform.stop.offset-rail.offset,
                           selected:index==passenger.destination,
                           boarding:atPlatform && passenger.phase == .platform && index==passenger.station,
                           exit:atPlatform && passenger.phase == .aboard && index==passenger.destination)
        }
        let rear=rail.offset-district.source.vehicle.span
        var sections=[Section]()
        var low=0.0
        for segment in district.source.route.segments{
            let length=zip(segment.points,segment.points.dropFirst()).reduce(0.0){
                $0+$1.0.distance($1.1)
            }
            let high=low+length
            let fraction=max(0,min(1,(rail.offset-low)/max(length,0.001)))
            sections.append(.init(id:segment.id,layer:segment.layer,start:low,end:high,
                                  occupied:rail.offset>=low && rear<=high,progress:fraction))
            low=high
        }
        let travelled:Double
        let remaining:Double?
        let progress:Double?
        if let boarding=ledger.active,route.stops.indices.contains(boarding.destination){
            let span=route.stops[boarding.destination].offset-boarding.offset
            travelled=max(0,min(span,rail.offset-boarding.offset))
            remaining=max(0,span-travelled)
            progress=span>0 ? travelled/span:nil
        }else if passenger.phase == .complete,let record=ledger.records.last{
            travelled=record.distance
            remaining=0
            progress=1
        }else{
            travelled=0
            remaining=nil
            progress=nil
        }
        let destinations:[Int]
        if passenger.phase == .complete,atPlatform,rail.nextStop==passenger.station{
            destinations=district.platforms.indices.filter{$0>passenger.station}
        }else{
            destinations=[]
        }
        return .init(route:route.id,revision:route.revision,stations:rows,sections:sections,
                     distanceTravelled:travelled,distanceRemaining:remaining,passengerProgress:progress,
                     routeProgress:serviceProgress,currentCar:passenger.car,
                     carCount:district.source.vehicle.cars,totalRides:ledger.totalRides,
                     verifiedRides:ledger.completed,legacyRides:ledger.legacyRides,
                     measuredMeters:ledger.measuredMeters,recentRides:ledger.records,
                     nextDestinations:destinations,feedback:feedback)
    }
}
