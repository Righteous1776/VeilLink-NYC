import Foundation

/// Visitor accommodation attached to the authored pavilion corridor.
/// These room numbers are fictional game identifiers, not NYC addresses.
/// The three doors share the existing source apartment asset and its
/// verified collision grid; no separate city or collectible system.
enum V15LodgingAction:Equatable{
    case checkIn
    case checkOut
    case enter(Int)
    case leave(Int)
    case rest
    var token:String{
        switch self{
        case .checkIn:return "lodging-check-in"
        case .checkOut:return "lodging-check-out"
        case .enter(let number):return "lodging-enter-"+String(number)
        case .leave(let number):return "lodging-leave-"+String(number)
        case .rest:return "lodging-rest"
        }
    }
    func title(chinese:Bool)->String{
        switch self{
        case .checkIn:return chinese ? "办理访客入住":"Check in"
        case .checkOut:return chinese ? "办理退房":"Check out"
        case .enter(let n):return chinese ? "进入 "+String(n)+" 房":"Enter room "+String(n)
        case .leave:return chinese ? "返回酒店走廊":"Return to corridor"
        case .rest:return chinese ? "在客房休息":"Rest in guest room"
        }
    }
}
struct V15LodgingDoor:Equatable,Identifiable{
    let id:Int
    let z:Double
    var approach:SIMD2<Double>{.init(0.375,z)}
    var sign:SIMD3<Float>{.init(1.12,1.75,Float(z))}
    var valid:Bool{
        (201...203).contains(id) && z.isFinite && abs(z)<5
    }
}
enum V15LodgingLayout{
    static let reception=SIMD2<Double>(-0.125,1.125)
    static let doors:[V15LodgingDoor]=[
        .init(id:201,z:-4.8),.init(id:202,z:2.4),.init(id:203,z:4.8)
    ]
    static let roomEntry=SIMD2<Double>(0,1.7)
    static let rest=SIMD2<Double>(0,0.75)
    static let receptionRadius=0.42
    static let doorRadius=0.38
    static let restRadius=0.40
    static func door(_ number:Int)->V15LodgingDoor?{doors.first{$0.id==number}}
    static func near(_ point:SIMD2<Double>,_ target:SIMD2<Double>,radius:Double)->Bool{
        point.x.isFinite && point.y.isFinite &&
        hypot(point.x-target.x,point.y-target.y)<=radius
    }
    static func corridorAction(_ position:SIMD2<Double>,stay:V15LodgingStay?)->V15LodgingAction?{
        if near(position,reception,radius:receptionRadius){
            return stay==nil ? .checkIn:.checkOut
        }
        guard let stay,stay.valid else{return nil}
        for door in doors where stay.room==nil || stay.room==door.id{
            if near(position,door.approach,radius:doorRadius){return .enter(door.id)}
        }
        return nil
    }
    static func roomAction(_ position:SIMD2<Double>,stay:V15LodgingStay)->V15LodgingAction?{
        guard stay.valid,let number=stay.room else{return nil}
        if near(position,roomEntry,radius:0.40){return .leave(number)}
        if !stay.rested && near(position,rest,radius:restRadius){return .rest}
        return nil
    }
    static func validate(corridor:(Double,Double)->Bool,room:(Double,Double)->Bool)->Bool{
        guard doors.count==3,Set(doors.map{$0.id}).count==3,doors.allSatisfy({$0.valid}),
              corridor(reception.x,reception.y),room(roomEntry.x,roomEntry.y),
              room(rest.x,rest.y) else{return false}
        return doors.allSatisfy{corridor($0.approach.x,$0.approach.y)}
    }
    static func markers(inRoom:Bool)->[SIMD4<Float>]{
        var vertices=[SIMD4<Float>]()
        func marker(_ p:SIMD2<Double>,color:UInt32){
            let x=Float(p.x),z=Float(p.y),w:Float=0.15,y:Float=0.022
            let points:[SIMD3<Float>]=[
                .init(x-w,y,z-w),.init(x+w,y,z-w),.init(x+w,y,z+w),
                .init(x-w,y,z-w),.init(x+w,y,z+w),.init(x-w,y,z+w)
            ]
            vertices+=points.map{.init($0.x,$0.y,$0.z,Float(color))}
        }
        if inRoom{
            marker(roomEntry,color:0x5c91ac)
            marker(rest,color:0x61aa91)
        }else{
            marker(reception,color:0xd5a64b)
            for door in doors{marker(door.approach,color:0x5c91ac)}
        }
        return vertices
    }
}
struct V15LodgingStay:Codable,Equatable{
    let id:String
    private(set) var room:Int?
    private(set) var rested=false
    init(id:UUID=UUID()){self.id=id.uuidString.lowercased()}
    var valid:Bool{
        UUID(uuidString:id)?.uuidString.lowercased()==id &&
        (room.map{V15LodgingLayout.door($0) != nil} ?? true) &&
        (!rested || room != nil)
    }
    mutating func assign(_ number:Int)->Bool{
        guard valid,V15LodgingLayout.door(number) != nil,room==nil || room==number else{return false}
        room=number
        return true
    }
    mutating func markRested()->Bool{
        guard valid,room != nil,!rested else{return false}
        rested=true
        return true
    }
}
struct V15LodgingObservation:Equatable{
    let epoch:UInt64
    let frame:UInt64
    let action:V15LodgingAction?
    let restID:String?
    let observedAt:Double
    var valid:Bool{
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        (restID.map{UUID(uuidString:$0)?.uuidString.lowercased()==$0} ?? true)
    }
    func fresh(now:Double,epoch:UInt64)->Bool{
        valid && self.epoch==epoch && now.isFinite && now>=observedAt && now-observedAt<=1.25
    }
}
