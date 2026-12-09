import Foundation

struct V12PedestrianCheckpoint:Codable,Equatable {
    struct Itinerary:Codable,Equatable {
        let phase:Int
        var path:[Int]
        var dwell:Int
        var retry:UInt64
        var valid:Bool {
            (0...3).contains(phase) && path.count<=64 &&
            path.allSatisfy{(0..<500_000).contains($0)} &&
            Set(path).count==path.count && (0...90).contains(dwell) && retry<=316_224_100
        }
    }
    struct Person:Codable,Equatable {
        let id:UInt32
        let route:Int
        let s,speed,distance:Double
        let visits:UInt32
        let deferred:Double
        var itinerary:Itinerary? = nil
        var valid:Bool {
            id>0 && route>=0 && route<500_000 && s.isFinite && (0...10_000).contains(s) &&
            speed.isFinite && (0...2).contains(speed) && distance.isFinite && (0...100_000_000).contains(distance) &&
            deferred.isFinite && (0...0.100001).contains(deferred) && (itinerary?.valid ?? true)
        }
    }
    struct Passenger:Codable,Equatable {
        let id,bus:UInt32
        let boardedAt,stopToken:UInt64
        let distance:Double
        let visits:UInt32
        var seat:Int? = nil
        var valid:Bool {(seat.map{(0..<12).contains($0)} ?? true) && id>0 && bus>0 && boardedAt<=316_224_000 && stopToken<=316_224_080 && distance.isFinite && (0...100_000_000).contains(distance)}
    }
    struct Scheduler:Codable,Equatable {
        let owner,cursor:Int
        let cellX,cellZ:Int32?
        var valid:Bool {
            guard (0..<96).contains(owner),(0..<500_000).contains(cursor),
                  (cellX==nil)==(cellZ==nil) else{return false}
            if let x=cellX,let z=cellZ{return (-15625...15625).contains(x) && (-15625...15625).contains(z)}
            return cursor==0
        }
    }
    let people:[Person]
    var passengers:[Passenger]? = nil
    var scheduler:Scheduler? = nil
    let nextID:UInt32
    let tick:UInt64
    var valid:Bool {
        let riders=passengers ?? []
        let ids=people.map(\.id)+riders.map(\.id)
        return (scheduler?.valid ?? true) && ids.count<=96 && nextID>0 && nextID<UInt32.max-96 && tick<=316_224_000 &&
        Set(ids).count==ids.count && people.allSatisfy{$0.valid && $0.id<nextID} &&
        riders.allSatisfy{$0.valid && $0.id<nextID} &&
        Dictionary(grouping:riders,by:{$0.bus}).values.allSatisfy{group in
            let seats=group.compactMap(\.seat)
            return group.count<=12 && Set(seats).count==seats.count
        }
    }
}
struct V12TrafficCheckpoint:Codable,Equatable {
    struct Car:Codable,Equatable {
        let slot,id,lane,terminalTicks:UInt32
        let link:Int32
        let s,speed,progress:Double
        var valid:Bool {
            slot<48 && id>0 && lane<100_000 && link>=(-1) && link<200_000 &&
            s.isFinite && (0...10_001).contains(s) && speed.isFinite && (0...11.001).contains(speed) &&
            progress.isFinite && (0...251).contains(progress)
        }
    }
    let tick,turns,cursor:UInt64
    let nextID,junctionCursor,target:UInt32
    let cars:[Car]
    var tripWords:[UInt32]? = nil
    // Optional schema preserves decoding of the pre-V15 actor checkpoint.
    struct RoadPolicy:Codable,Equatable{
        let schema,legacyFleetEnabled,roadFamilyMask:UInt32
        var valid:Bool{schema==1 && legacyFleetEnabled<=1 && roadFamilyMask != 0 && (roadFamilyMask & ~UInt32(62))==0}
    }
    var roadPolicy:RoadPolicy? = nil
    var valid:Bool {
        guard tick<=316_224_000,cursor<=100_000,nextID>0,nextID<UInt32.max-48,junctionCursor<48,target<=48,cars.count<=48,(tripWords.map{$0.count>=3 && $0.count<=26000} ?? true) else{return false}
        return (roadPolicy?.valid ?? true) && Set(cars.map(\.id)).count==cars.count && Set(cars.map(\.slot)).count==cars.count && cars.allSatisfy{$0.valid && $0.id<nextID}
    }
}
struct V12ActorCheckpoint:Codable,Equatable {
    let traffic:V12TrafficCheckpoint
    let pedestrians:V12PedestrianCheckpoint?
    let elapsed:Double
    var valid:Bool {
        let ids=Set(traffic.cars.map(\.id))
        return traffic.valid && (pedestrians?.valid ?? true) && elapsed.isFinite && (0...31_622_400).contains(elapsed) &&
            (pedestrians?.passengers ?? []).allSatisfy{ids.contains($0.bus) && $0.bus%12==0 && $0.boardedAt<=traffic.tick}
    }
}
