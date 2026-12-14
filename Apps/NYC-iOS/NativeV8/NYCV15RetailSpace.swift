import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct V15RetailPoint:Equatable {
    let x,z:Double
    var valid:Bool{x.isFinite && z.isFinite && abs(x)<=10 && abs(z)<=10}
    func distance(to p:Self)->Double{hypot(x-p.x,z-p.z)}
}
struct V15RetailRect:Equatable {
    let minX,maxX,minZ,maxZ:Double
    var valid:Bool{
        [minX,maxX,minZ,maxZ].allSatisfy{$0.isFinite && abs($0)<=10} &&
        minX<maxX && minZ<maxZ
    }
    var width:Double{maxX-minX}
    var depth:Double{maxZ-minZ}
    var center:V15RetailPoint{.init(x:(minX+maxX)/2,z:(minZ+maxZ)/2)}
    func contains(_ point:V15RetailPoint,margin:Double=0)->Bool{
        point.x>=minX-margin && point.x<=maxX+margin &&
        point.z>=minZ-margin && point.z<=maxZ+margin
    }
    func overlaps(_ other:Self,margin:Double=0)->Bool{
        minX-margin<other.maxX && maxX+margin>other.minX &&
        minZ-margin<other.maxZ && maxZ+margin>other.minZ
    }
    var cgRect:CGRect{CGRect(x:CGFloat(minX),y:CGFloat(minZ),width:CGFloat(width),height:CGFloat(depth))}
    func expanded(_ margin:Double)->Self{
        .init(minX:minX-margin,maxX:maxX+margin,minZ:minZ-margin,maxZ:maxZ+margin)
    }
}
struct V15RetailFixture:Equatable,Identifiable{
    let id:String
    let department:V15RetailDepartment
    let footprint:V15RetailRect
    let approach:V15RetailPoint
    let facesRight:Bool
    var valid:Bool{
        V15RetailID.valid(id) && footprint.valid && approach.valid &&
        (0.28...0.65).contains(footprint.width) &&
        (1.0...1.8).contains(footprint.depth) &&
        !footprint.contains(approach,margin:0.30)
    }
}
enum V15RetailStation:Equatable,Hashable {
    case shelf(V15RetailDepartment)
    case checkout
    var id:String{
        switch self{
        case .shelf(let department):return "shelf-"+department.rawValue
        case .checkout:return "checkout"
        }
    }
}
struct V15RetailLayout {
    static let clearance=0.30
    static let serviceRadius=0.52
    static let checkout=V15RetailPoint(x:-0.125,z:-2.125)
    static let fixtures:[V15RetailFixture]=[
        .init(id:"shelf-drinks",department:.drinks,
              footprint:.init(minX:2.15,maxX:2.78,minZ:-4.55,maxZ:-3.05),
              approach:.init(x:1.375,z:-3.875),facesRight:false),
        .init(id:"shelf-bakery",department:.bakery,
              footprint:.init(minX:2.15,maxX:2.78,minZ:-0.15,maxZ:1.35),
              approach:.init(x:1.375,z:0.625),facesRight:false),
        .init(id:"shelf-groceries",department:.groceries,
              footprint:.init(minX:2.15,maxX:2.78,minZ:2.75,maxZ:4.25),
              approach:.init(x:1.375,z:3.375),facesRight:false),
        .init(id:"shelf-household",department:.household,
              footprint:.init(minX:-2.78,maxX:-2.15,minZ:2.75,maxZ:4.25),
              approach:.init(x:-1.375,z:3.375),facesRight:true)
    ]
    static var obstacleRects:[CGRect]{fixtures.map{$0.footprint.expanded(clearance).cgRect}}
    static func clear(_ x:Double,_ z:Double)->Bool{
        let point=V15RetailPoint(x:x,z:z)
        return point.valid && !fixtures.contains{$0.footprint.contains(point,margin:clearance)}
    }
    static func station(_ x:Double,_ z:Double)->V15RetailStation?{
        let point=V15RetailPoint(x:x,z:z)
        guard clear(x,z) else{return nil}
        if point.distance(to:checkout)<=serviceRadius{return .checkout}
        guard let fixture=fixtures.first(where:{point.distance(to:$0.approach)<=serviceRadius}) else{return nil}
        return .shelf(fixture.department)
    }
    static func position(_ station:V15RetailStation)->V15RetailPoint?{
        switch station{
        case .checkout:return checkout
        case .shelf(let department):return fixtures.first{$0.department==department}?.approach
        }
    }
    static func validate(baseClear:(Double,Double)->Bool,entry:V15RetailPoint,exit:V15RetailPoint,amenity:V15RetailPoint)->Bool{
        guard fixtures.count==V15RetailDepartment.allCases.count,
              Set(fixtures.map{$0.department}).count==fixtures.count,
              fixtures.allSatisfy({$0.valid}),
              [entry,exit,amenity,checkout].allSatisfy({$0.valid && baseClear($0.x,$0.z) && clear($0.x,$0.z)}) else{return false}
        for (i,fixture) in fixtures.enumerated(){
            guard baseClear(fixture.approach.x,fixture.approach.z),
                  clear(fixture.approach.x,fixture.approach.z),
                  station(fixture.approach.x,fixture.approach.z) == .shelf(fixture.department) else{return false}
            for other in fixtures.dropFirst(i+1){
                guard !fixture.footprint.overlaps(other.footprint,margin:clearance) else{return false}
            }
        }
        // Same quarter-meter lattice as the source-derived mall nav grid.
        // The explicit connectivity proof ensures no new fixture seals a portal.
        func cell(_ p:V15RetailPoint)->SIMD2<Int>{.init(Int(floor(p.x*4)),Int(floor(p.z*4)))}
        func point(_ c:SIMD2<Int>)->V15RetailPoint{.init(x:(Double(c.x)+0.5)/4,z:(Double(c.y)+0.5)/4)}
        let origin=cell(entry)
        var seen=Set([origin]),queue=[origin],cursor=0
        let steps=[SIMD2<Int>(1,0),SIMD2<Int>(-1,0),SIMD2<Int>(0,1),SIMD2<Int>(0,-1)]
        while cursor<queue.count && queue.count<=2400{
            let current=queue[cursor];cursor+=1
            for step in steps{
                let next=SIMD2(current.x+step.x,current.y+step.y)
                guard !seen.contains(next) else{continue}
                let p=point(next)
                guard p.valid,baseClear(p.x,p.z),clear(p.x,p.z) else{continue}
                seen.insert(next);queue.append(next)
            }
        }
        guard queue.count<=2400 else{return false}
        return ([exit,amenity,checkout]+fixtures.map{$0.approach}).allSatisfy{seen.contains(cell($0))}
    }
}
