import Foundation

/// Guide state is deliberately distinct from physical passenger mobility.
enum V15JourneyPhase:String,Codable{
    case access,waiting,transfer,exit,completed
}

/// Copied evidence from the native passenger owner. Proximity and map
/// commands cannot synthesize a completed ride.
struct V15JourneyPassengerEvidence:Equatable{
    enum Kind:Equatable{case attached,exited}
    let kind:Kind
    let token:UInt64
    let bus:UInt32
    let originLane:Int
    let destinationLane:Int
    let atDestination:Bool

    var valid:Bool{
        token>0 && bus>0 && originLane>=0 && destinationLane>=0 &&
        originLane != destinationLane
    }
    func matches(_ leg:V15JourneyLeg)->Bool{
        valid && originLane==leg.origin.lane && destinationLane==leg.destination.lane
    }
    func sameRide(as other:Self)->Bool{
        token==other.token && bus==other.bus && originLane==other.originLane &&
        destinationLane==other.destinationLane
    }
}

struct V15JourneyProgress:Equatable{
    let plan:V15JourneyPlan
    private(set) var index=0
    private(set) var phase:V15JourneyPhase = .access
    private(set) var position:SIMD2<Double>?
    private(set) var epoch:UInt64?
    private(set) var frame:UInt64=0
    private(set) var activePassenger:V15JourneyPassengerEvidence?
    var riding:Bool{activePassenger != nil}

    var leg:V15JourneyLeg?{
        plan.legs.indices.contains(index) ? plan.legs[index]:nil
    }

    var target:SIMD2<Double>?{
        switch phase{
        case .access,.transfer:return leg?.origin.position
        case .waiting:return riding ? nil:leg?.origin.position
        case .exit:return plan.to
        case .completed:return nil
        }
    }

    var distance:Double?{
        guard let position,let target else{return nil}
        return V15TransitGuide.distance(position,target)
    }

    init(plan:V15JourneyPlan){self.plan=plan}

    /// Only qualified slow outdoor walking observations can advance a guide.
    @discardableResult
    mutating func observe(epoch:UInt64,frame:UInt64,position:SIMD2<Double>,
                          mode:String,indoors:Bool,speed:Double,
                          passenger:V15JourneyPassengerEvidence?=nil)->Bool{
        guard plan.valid,V15JourneyNetwork.valid(position),
              speed.isFinite,speed>=0,frame>0 else{return false}
        if let previous=self.epoch{
            guard epoch>previous || (epoch==previous && frame>self.frame) else{return false}
            if epoch != previous{activePassenger=nil}
        }
        self.epoch=epoch
        self.frame=frame
        self.position=nil
        if indoors{
            activePassenger=nil
            return false
        }
        if phase == .waiting,let leg{
            if mode=="busPassenger"{
                if let passenger,passenger.kind == .attached,passenger.matches(leg){
                    if let activePassenger{
                        if !activePassenger.sameRide(as:passenger){self.activePassenger=nil}
                    }else if !passenger.atDestination,
                              V15TransitGuide.distance(position,leg.origin.position)<=35{
                        activePassenger=passenger
                    }
                }else if passenger != nil{
                    activePassenger=nil
                }
                return false
            }
            if let ride=activePassenger{
                activePassenger=nil
                if mode=="walk",speed<=1.5,let passenger,
                   passenger.kind == .exited,passenger.matches(leg),
                   passenger.sameRide(as:ride),passenger.atDestination,
                   V15TransitGuide.distance(position,leg.destination.position)<=35{
                    self.position=position
                    advanceLeg()
                    return true
                }
            }
        }
        guard mode=="walk",speed<=1.5 else{return false}
        self.position=position
        guard let target,V15TransitGuide.distance(position,target)<=12 else{return false}
        switch phase{
        case .access,.transfer:
            phase = .waiting
            return true
        case .exit:
            phase = .completed
            return true
        case .waiting,.completed:return false
        }
    }

    /// Explicit confirmation near the far stop is not a completed bus ride.
    @discardableResult
    mutating func confirmArrival(epoch:UInt64,frame:UInt64,position:SIMD2<Double>)->Bool{
        guard phase == .waiting,!riding,let leg,self.epoch==epoch,self.frame==frame,
              self.position==position,V15JourneyNetwork.valid(position),
              V15TransitGuide.distance(position,leg.destination.position)<=12 else{return false}
        advanceLeg()
        return true
    }

    private mutating func advanceLeg(){
        activePassenger=nil
        if index+1<plan.legs.count{
            index+=1
            phase = .transfer
        }else{phase = .exit}
    }

    mutating func restore(index:Int,phase:V15JourneyPhase)->Bool{
        guard plan.valid,plan.legs.indices.contains(index),
              (phase != .access || index==0),
              (phase != .transfer || index>0),
              (![.exit,.completed].contains(phase) || index==plan.legs.count-1) else{return false}
        self.index=index
        self.phase=phase
        position=nil
        epoch=nil
        frame=0
        activePassenger=nil
        return true
    }
}

struct V15JourneySaved:Codable,Equatable{
    struct Point:Codable,Equatable{
        let x:Double
        let z:Double
        init(_ v:SIMD2<Double>){x=v.x;z=v.y}
        var vector:SIMD2<Double>{SIMD2(x,z)}
        var valid:Bool{V15JourneyNetwork.valid(vector)}
    }

    struct Leg:Codable,Equatable{
        let service:Int
        let reversed:Bool
        let originLane:Int
        let destinationLane:Int
        let origin:Point
        let destination:Point
        let meters:Double

        init(_ row:V15JourneyLeg){
            service=row.id.service
            reversed=row.id.reversed
            originLane=row.origin.lane
            destinationLane=row.destination.lane
            origin=Point(row.origin.position)
            destination=Point(row.destination.position)
            meters=row.meters
        }

        var valid:Bool{
            service>=0 && originLane>=0 && destinationLane>=0 &&
            originLane != destinationLane && origin.valid && destination.valid &&
            meters.isFinite && meters>0
        }

        func matches(_ row:V15JourneyLeg)->Bool{
            service==row.id.service && reversed==row.id.reversed &&
            originLane==row.origin.lane && destinationLane==row.destination.lane &&
            origin.vector==row.origin.position && destination.vector==row.destination.position &&
            meters==row.meters
        }
    }

    let schema:Int
    let origin:Point
    let destination:Point
    let legs:[Leg]
    let index:Int
    let phase:V15JourneyPhase

    init(_ progress:V15JourneyProgress){
        schema=1
        origin=Point(progress.plan.from)
        destination=Point(progress.plan.to)
        legs=progress.plan.legs.map(Leg.init)
        index=progress.index
        phase=progress.phase
    }

    var valid:Bool{
        schema==1 && origin.valid && destination.valid &&
        (1...3).contains(legs.count) && legs.allSatisfy(\.valid) &&
        Set(legs.map(\.service)).count==legs.count && legs.indices.contains(index) &&
        (phase != .access || index==0) &&
        (phase != .transfer || index>0) &&
        (![.exit,.completed].contains(phase) || index==legs.count-1)
    }

    func resolve(_ network:V15JourneyNetwork)->V15JourneyProgress?{
        guard valid else{return nil}
        var resolved:[V15JourneyLeg]=[]
        for saved in legs{
            guard let row=network.legs.first(where:saved.matches) else{return nil}
            resolved.append(row)
        }
        guard let first=resolved.first,let last=resolved.last else{return nil}
        let transfers=zip(resolved,resolved.dropFirst()).map{
            V15TransitGuide.distance($0.0.destination.position,$0.1.origin.position)
        }
        let plan=V15JourneyPlan(from:origin.vector,to:destination.vector,legs:resolved,
                                access:V15TransitGuide.distance(origin.vector,first.origin.position),
                                transfers:transfers,
                                exit:V15TransitGuide.distance(last.destination.position,destination.vector))
        guard plan.valid else{return nil}
        var result=V15JourneyProgress(plan:plan)
        return result.restore(index:index,phase:phase) ? result:nil
    }
}

/// Separate bounded save; corrupt records are never silently replaced.
final class V15JourneyStore{
    enum Fault:Error{case invalid,oversized,protected}
    let url:URL
    private(set) var protected=false
    static let maximumBytes=16*1024

    init(url:URL){self.url=url}

    func load()throws->V15JourneySaved?{
        guard FileManager.default.fileExists(atPath:url.path) else{return nil}
        do{
            guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                  size>0,size<=Self.maximumBytes else{throw Fault.oversized}
            let data=try Data(contentsOf:url)
            guard data.count<=Self.maximumBytes else{throw Fault.oversized}
            let value=try JSONDecoder().decode(V15JourneySaved.self,from:data)
            guard value.valid else{throw Fault.invalid}
            return value
        }catch{
            protected=true
            throw error
        }
    }

    func save(_ progress:V15JourneyProgress)throws{
        guard !protected else{throw Fault.protected}
        let value=V15JourneySaved(progress)
        guard value.valid,progress.plan.valid else{throw Fault.invalid}
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        let data=try encoder.encode(value)
        guard data.count<=Self.maximumBytes else{throw Fault.oversized}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }

    func reset()throws{
        if FileManager.default.fileExists(atPath:url.path){try FileManager.default.removeItem(at:url)}
        protected=false
    }
}
