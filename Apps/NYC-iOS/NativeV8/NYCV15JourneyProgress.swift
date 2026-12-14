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
    private var boardingFrame:UInt64?
    private(set) var ledger=V15JourneyReceiptLedger()
    var riding:Bool{activePassenger != nil}
    private mutating func clearPassenger(){
        activePassenger=nil
        boardingFrame=nil
    }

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
              speed.isFinite,speed>=0,epoch>0,frame>0 else{return false}
        if let previous=self.epoch{
            guard epoch>previous || (epoch==previous && frame>self.frame) else{return false}
            if epoch != previous{clearPassenger()}
        }
        self.epoch=epoch
        self.frame=frame
        self.position=nil
        if indoors{
            clearPassenger()
            return false
        }
        if phase == .waiting,let leg{
            if mode=="busPassenger"{
                if let passenger,passenger.kind == .attached,passenger.matches(leg){
                    if let activePassenger{
                        if !activePassenger.sameRide(as:passenger){clearPassenger()}
                    }else if !passenger.atDestination,
                              V15TransitGuide.distance(position,leg.origin.position)<=35{
                        activePassenger=passenger
                        boardingFrame=frame
                    }
                }else if passenger != nil{
                    clearPassenger()
                }
                return false
            }
            if let ride=activePassenger{
                let board=boardingFrame
                clearPassenger()
                if mode=="walk",speed<=1.5,let passenger,let board,
                   passenger.kind == .exited,passenger.matches(leg),
                   passenger.sameRide(as:ride),passenger.atDestination,
                   V15TransitGuide.distance(position,leg.destination.position)<=35{
                    let receipt=V15JourneyLegReceipt.native(leg,index:index,epoch:epoch,
                        boardingFrame:board,arrivalFrame:frame,bus:ride.bus)
                    guard ledger.append(receipt,plan:plan) else{return false}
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
        let receipt=V15JourneyLegReceipt.walking(leg,index:index,epoch:epoch,frame:frame)
        guard ledger.append(receipt,plan:plan) else{return false}
        advanceLeg()
        return true
    }

    private mutating func advanceLeg(){
        clearPassenger()
        if index+1<plan.legs.count{
            index+=1
            phase = .transfer
        }else{phase = .exit}
    }

    mutating func restore(index:Int,phase:V15JourneyPhase,ledger:V15JourneyReceiptLedger?=nil)->Bool{
        guard plan.valid,plan.legs.indices.contains(index),
              (phase != .access || index==0),
              (phase != .transfer || index>0),
              (![.exit,.completed].contains(phase) || index==plan.legs.count-1) else{return false}
        let next=ledger ?? V15JourneyReceiptLedger.migrated(plan:plan,index:index,phase:phase)
        guard next.valid(plan:plan,index:index,phase:phase) else{return false}
        self.index=index
        self.phase=phase
        self.ledger=next
        position=nil
        epoch=nil
        frame=0
        clearPassenger()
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
    var receiptLedger:V15JourneyReceiptLedger?=nil

    init(_ progress:V15JourneyProgress){
        schema=1
        origin=Point(progress.plan.from)
        destination=Point(progress.plan.to)
        legs=progress.plan.legs.map(Leg.init)
        index=progress.index
        phase=progress.phase
        receiptLedger=progress.ledger
    }

    var valid:Bool{
        guard schema==1 && origin.valid && destination.valid &&
        (1...3).contains(legs.count) && legs.allSatisfy(\.valid) &&
        Set(legs.map(\.service)).count==legs.count && legs.indices.contains(index) &&
        (phase != .access || index==0) &&
        (phase != .transfer || index>0) &&
        (![.exit,.completed].contains(phase) || index==legs.count-1) else{return false}
        if let receiptLedger{
            guard receiptLedger.receipts.count==V15JourneyReceiptLedger.completedCount(index:index,phase:phase) else{return false}
            for (i,receipt) in receiptLedger.receipts.enumerated(){
                guard legs.indices.contains(i),receipt.valid,receipt.index==i,
                      receipt.service==legs[i].service,receipt.reversed==legs[i].reversed,
                      receipt.originLane==legs[i].originLane,receipt.destinationLane==legs[i].destinationLane,
                      receipt.nominalRouteMeters==legs[i].meters else{return false}
            }
        }
        return true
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
        return result.restore(index:index,phase:phase,ledger:receiptLedger) ? result:nil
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


// MARK: - Directed journey completion receipts

/// A completed station guide leg may be a native ride, explicit walking
/// confirmation, or migrated history without evidence. These must never
/// be merged into a single claimed passenger-distance statistic.
struct V15JourneyLegReceipt:Codable,Equatable,Identifiable{
    enum Method:String,Codable,Equatable{
        case nativePassenger
        case walkingConfirmation
        case legacyUnknown
    }

    let index:Int
    let service:Int
    let reversed:Bool
    let originLane:Int
    let destinationLane:Int
    let method:Method
    let epoch:UInt64?
    let boardingFrame:UInt64?
    let arrivalFrame:UInt64?
    let bus:UInt32?
    let nominalRouteMeters:Double

    var id:Int{index}

    var valid:Bool{
        (0..<3).contains(index) && service>=0 && originLane>=0 &&
        destinationLane>=0 && originLane != destinationLane &&
        nominalRouteMeters.isFinite && nominalRouteMeters>0 &&
        nominalRouteMeters<=2_000_000 && evidenceValid
    }

    private var evidenceValid:Bool{
        switch method{
        case .nativePassenger:
            guard let epoch,let boardingFrame,let arrivalFrame,let bus else{return false}
            return epoch>0 && boardingFrame>0 && arrivalFrame>boardingFrame && bus>0
        case .walkingConfirmation:
            guard let epoch,let arrivalFrame else{return false}
            return epoch>0 && arrivalFrame>0 && boardingFrame==nil && bus==nil
        case .legacyUnknown:
            return epoch==nil && boardingFrame==nil && arrivalFrame==nil && bus==nil
        }
    }

    func matches(_ leg:V15JourneyLeg,index:Int)->Bool{
        valid && self.index==index && service==leg.id.service &&
        reversed==leg.id.reversed && originLane==leg.origin.lane &&
        destinationLane==leg.destination.lane && nominalRouteMeters==leg.meters
    }

    static func legacy(_ leg:V15JourneyLeg,index:Int)->Self{
        .init(index:index,service:leg.id.service,reversed:leg.id.reversed,
              originLane:leg.origin.lane,destinationLane:leg.destination.lane,
              method:.legacyUnknown,epoch:nil,boardingFrame:nil,arrivalFrame:nil,
              bus:nil,nominalRouteMeters:leg.meters)
    }

    static func walking(_ leg:V15JourneyLeg,index:Int,epoch:UInt64,frame:UInt64)->Self{
        .init(index:index,service:leg.id.service,reversed:leg.id.reversed,
              originLane:leg.origin.lane,destinationLane:leg.destination.lane,
              method:.walkingConfirmation,epoch:epoch,boardingFrame:nil,arrivalFrame:frame,
              bus:nil,nominalRouteMeters:leg.meters)
    }

    static func native(_ leg:V15JourneyLeg,index:Int,epoch:UInt64,boardingFrame:UInt64,
                       arrivalFrame:UInt64,bus:UInt32)->Self{
        .init(index:index,service:leg.id.service,reversed:leg.id.reversed,
              originLane:leg.origin.lane,destinationLane:leg.destination.lane,
              method:.nativePassenger,epoch:epoch,boardingFrame:boardingFrame,
              arrivalFrame:arrivalFrame,bus:bus,nominalRouteMeters:leg.meters)
    }
}

struct V15JourneyReceiptLedger:Codable,Equatable{
    private(set) var receipts:[V15JourneyLegReceipt]=[]

    static func completedCount(index:Int,phase:V15JourneyPhase)->Int{
        switch phase{
        case .exit,.completed:return index+1
        case .access,.waiting,.transfer:return index
        }
    }

    var nativeCount:Int{receipts.filter{$0.method == .nativePassenger}.count}
    var walkingCount:Int{receipts.filter{$0.method == .walkingConfirmation}.count}
    var unknownCount:Int{receipts.filter{$0.method == .legacyUnknown}.count}
    var nominalPassengerRouteMeters:Double{
        receipts.filter{$0.method == .nativePassenger}.reduce(0){$0+$1.nominalRouteMeters}
    }

    static func migrated(plan:V15JourneyPlan,index:Int,phase:V15JourneyPhase)->Self{
        let count=completedCount(index:index,phase:phase)
        return .init(receipts:plan.legs.prefix(max(0,count)).enumerated().map{
            .legacy($0.element,index:$0.offset)
        })
    }

    func valid(plan:V15JourneyPlan,index:Int,phase:V15JourneyPhase)->Bool{
        guard plan.valid,plan.legs.indices.contains(index),
              receipts.count==Self.completedCount(index:index,phase:phase),
              receipts.count<=plan.legs.count else{return false}
        for (i,row) in receipts.enumerated(){
            guard row.matches(plan.legs[i],index:i) else{return false}
        }
        // Frame identity is scoped to a live session. A restored game can
        // restart its epoch counter, so cross-session ordering is not
        // inferred from saved epoch values.
        return true
    }

    @discardableResult
    mutating func append(_ receipt:V15JourneyLegReceipt,plan:V15JourneyPlan)->Bool{
        guard receipts.count<plan.legs.count,receipt.index==receipts.count,
              receipt.matches(plan.legs[receipts.count],index:receipts.count),
              receipt.method != .legacyUnknown else{return false}
        receipts.append(receipt)
        return true
    }
}
