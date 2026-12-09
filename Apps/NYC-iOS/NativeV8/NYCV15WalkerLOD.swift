import Foundation

/// Bounded source crowd policy. All LODs share the same stable actor ID and
/// motion clock. The scheduler chooses presentation only; it never changes
/// physics, route choice, actor lifetime, or passenger ownership.
enum V15WalkerLODPolicy{
    static let maximumActors=8
    static let triangleBudget=60000
    static let triangles=[27997,8999,1799]
    struct Request:Equatable{
        let id:UInt32
        let distance:Double
    }
    struct Assignment:Equatable{
        let id:UInt32
        let lod:Int
        var triangles:Int{V15WalkerLODPolicy.triangles[lod]}
    }
    struct Plan:Equatable{
        let assignments:[Assignment]
        var triangles:Int{assignments.reduce(0){$0+$1.triangles}}
        var ids:Set<UInt32>{Set(assignments.map{$0.id})}
        var valid:Bool{
            assignments.count<=maximumActors &&
            assignments.allSatisfy{(0...2).contains($0.lod)} &&
            ids.count==assignments.count && triangles<=triangleBudget &&
            assignments.filter{$0.lod==0}.count<=1 &&
            assignments.filter{$0.lod==1}.count<=2
        }
        var byID:[UInt32:Int]{Dictionary(uniqueKeysWithValues:assignments.map{($0.id,$0.lod)})}
    }
    static func desired(distance:Double,previous:Int?)->Int{
        // Enter at 5/11 metres, leave at 7/14. A single frame at a
        // threshold cannot repeatedly swap two differently detailed meshes.
        if previous==0 && distance<=7{return 0}
        if distance<=5{return 0}
        if previous==1 && distance<=14{return 1}
        return distance<=11 ? 1:2
    }
    static func build(_ input:[Request],previous:[UInt32:Int],available:Set<Int>)->Plan{
        let allowed=available.intersection([0,1,2])
        guard allowed.contains(2) else{return .init(assignments:[])}
        var unique=[UInt32:Double]()
        for request in input where request.distance.isFinite && request.distance>=0{
            guard request.distance<=(previous[request.id] != nil ? 25:22) else{continue}
            unique[request.id]=Swift.min(unique[request.id] ?? .infinity,request.distance)
        }
        let ordered=unique.sorted{
            let a=$0.value-(previous[$0.key] != nil ? 2:0)
            let b=$1.value-(previous[$1.key] != nil ? 2:0)
            return a==b ? $0.key<$1.key:a<b
        }.prefix(maximumActors)
        var rows=[Assignment](),remaining=triangleBudget
        var high=0,medium=0
        for (index,pair) in ordered.enumerated(){
            let id=pair.key,distance=pair.value
            let target=desired(distance:distance,previous:previous[id])
            let tail=ordered.count-index-1
            // Reserve the cheapest valid model for every remaining actor.
            for lod in target...2 where allowed.contains(lod){
                guard (lod != 0 || high<1),(lod != 1 || medium<2),
                      triangles[lod]+tail*triangles[2]<=remaining else{continue}
                rows.append(.init(id:id,lod:lod))
                remaining-=triangles[lod]
                if lod==0{high+=1}
                if lod==1{medium+=1}
                break
            }
        }
        let result=Plan(assignments:rows)
        return result.valid ? result:.init(assignments:[])
    }
}
