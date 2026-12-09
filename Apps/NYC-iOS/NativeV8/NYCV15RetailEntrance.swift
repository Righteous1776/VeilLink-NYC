import Foundation

// These are game-assigned portal positions on existing generated facades,
// never an assertion of an actual NYC business, door, or accessible entrance.
enum V15RetailFacade:Int,CaseIterable,Codable{
    case west=0,east=1,north=2,south=3
    var axis:SIMD2<Double>{
        switch self{
        case .west:return .init(-1,0)
        case .east:return .init(1,0)
        case .north:return .init(0,-1)
        case .south:return .init(0,1)
        }
    }
    var tangent:SIMD2<Double>{
        switch self{
        case .west,.east:return .init(0,1)
        case .north,.south:return .init(1,0)
        }
    }
}
struct V15RetailPortalCell:Hashable,Codable {
    let x,z:Int32
    static func at(x:Double,z:Double)->Self?{
        guard x.isFinite,z.isFinite,abs(x)<=1e6,abs(z)<=1e6 else{return nil}
        return .init(x:Int32(floor(x/64)),z:Int32(floor(z/64)))
    }
    var valid:Bool{abs(Int64(x))<=15626 && abs(Int64(z))<=15626}
}
struct V15RetailMassingRecord:Equatable{
    let id:UInt32
    let material:Int
    let centerX,centerY,centerZ:Double
    let width,height,depth,yaw:Double
    let faceBits:UInt32
    let tone:Double
    init?(_ center:SIMD4<Float>,_ dimensions:SIMD4<Float>,_ info:SIMD4<Float>){
        let raw=[center.x,center.y,center.z,center.w,dimensions.x,dimensions.y,
                 dimensions.z,dimensions.w,info.x,info.y,info.z,info.w]
        guard raw.allSatisfy({$0.isFinite}),
              center.w.rounded()==center.w,(0...5).contains(center.w),
              (0...16777215).contains(info.x),info.x.rounded()==info.x,
              (0...4095).contains(info.z),info.z.rounded()==info.z,
              (0...1).contains(info.y),
              abs(center.x)<=1e6,abs(center.z)<=1e6,abs(center.y)<=10000,
              (3...150).contains(dimensions.x),(3.3...350).contains(dimensions.y),
              (3...150).contains(dimensions.z),abs(dimensions.w)<=7 else{return nil}
        let bits=UInt32(info.z)
        guard (0..<4).allSatisfy({((bits>>($0*3))&7)<=4}) else{return nil}
        id=UInt32(info.x);material=Int(center.w)
        centerX=Double(center.x);centerY=Double(center.y);centerZ=Double(center.z)
        width=Double(dimensions.x);height=Double(dimensions.y)
        depth=Double(dimensions.z);yaw=Double(dimensions.w);faceBits=bits;tone=Double(info.y)
    }
    var base:Double{centerY-height/2}
    func wall(_ face:V15RetailFacade)->Int{Int((faceBits>>(face.rawValue*3))&7)}
    func rotate(_ value:SIMD2<Double>)->SIMD2<Double>{
        .init(value.x*cos(yaw)+value.y*sin(yaw),-value.x*sin(yaw)+value.y*cos(yaw))
    }
    func span(_ face:V15RetailFacade)->Double{
        face == .west || face == .east ? depth:width
    }
    func normalExtent(_ face:V15RetailFacade)->Double{
        face == .west || face == .east ? width/2:depth/2
    }
    /// Match the facade shader's whole-bay spacing. The selected bay remains
    /// a fictional game entrance, not an assertion that the source has a door.
    func bayOffset(_ face:V15RetailFacade)->Double?{
        guard wall(face)==0 else{return nil}
        let nominal=[2.6,2.4,2.2,2.7,2.5,2.9][material]
        let length=span(face)
        let pier=material<3 ? min(1.2,length*0.2):0
        let inner=length-2*pier
        guard inner>=2 else{return nil}
        let count=max(1,Int(floor(inner/nominal+0.5)))
        let step=inner/Double(count)
        guard step>=1.4 else{return nil}
        let index=min(count-1,Int(floor(tone*Double(count))))
        return -length/2+pier+(Double(index)+0.5)*step
    }
    func portal(_ face:V15RetailFacade,cell:V15RetailPortalCell)->V15RetailPortal?{
        guard let offset=bayOffset(face),abs(base)<=10000 else{return nil}
        let normal=rotate(face.axis),tangent=rotate(face.tangent)
        let relative=normal*normalExtent(face)+tangent*offset
        let wall=SIMD2(centerX+relative.x,centerZ+relative.y)
        let approach=wall+normal*1.05
        let portal=V15RetailPortal(id:"market-\(id)-\(face.rawValue)",building:id,
                                   facade:face,cell:cell,wallX:wall.x,wallZ:wall.y,
                                   normalX:normal.x,normalZ:normal.y,base:base,
                                   approachX:approach.x,approachZ:approach.y)
        return portal.valid ? portal:nil
    }
}
struct V15RetailPortal:Equatable,Identifiable{
    let id:String
    let building:UInt32
    let facade:V15RetailFacade
    let cell:V15RetailPortalCell
    let wallX,wallZ,normalX,normalZ,base,approachX,approachZ:Double
    var valid:Bool{
        V15RetailID.valid(id) && id=="market-\(building)-\(facade.rawValue)" &&
        cell.valid && [wallX,wallZ,normalX,normalZ,base,approachX,approachZ].allSatisfy{$0.isFinite} &&
        [wallX,wallZ,approachX,approachZ].allSatisfy{abs($0)<=1e6} &&
        abs(base)<=10000 && abs(hypot(normalX,normalZ)-1)<0.001 &&
        hypot(approachX-wallX-normalX*1.05,approachZ-wallZ-normalZ*1.05)<0.001
    }
    var approachCell:V15RetailPortalCell?{.at(x:approachX,z:approachZ)}
    func distance(x:Double,z:Double)->Double{hypot(x-approachX,z-approachZ)}
    func near(x:Double,z:Double,ground:Double)->Bool{
        guard valid,x.isFinite,z.isFinite,ground.isFinite,abs(ground-base)<=0.60 else{return false}
        let dx=x-wallX,dz=z-wallZ
        let outward=dx*normalX+dz*normalZ
        let lateral=abs(dx*(-normalZ)+dz*normalX)
        return outward>=0.42 && outward<=1.85 && lateral<=0.85 && distance(x:x,z:z)<=1.15
    }
}
struct V15RetailPortalSource {
    let cell:V15RetailPortalCell
    let revision:String
    let vertices:[SIMD4<Float>]
}
struct V15RetailPortalIndex {
    private struct Entry{
        let revision:String
        let portals:[V15RetailPortal]
    }
    private var cells:[V15RetailPortalCell:Entry]=[:]
    static let maximumCells=128
    static let maximumPortalsPerCell=192
    var count:Int{cells.values.reduce(0){$0+$1.portals.count}}
    mutating func clear(){cells.removeAll(keepingCapacity:true)}
    mutating func reconcile(_ sources:[V15RetailPortalSource],installed:Set<V15RetailPortalCell>){
        guard sources.count<=Self.maximumCells,installed.count<=Self.maximumCells else{clear();return}
        let ids=Set(sources.map{$0.cell})
        guard ids.count==sources.count else{clear();return}
        cells=cells.filter{installed.contains($0.key) && ids.contains($0.key)}
        for source in sources where installed.contains(source.cell){
            guard source.cell.valid,!source.revision.isEmpty,source.revision.utf8.count<=128,
                  source.vertices.count%3==0,source.vertices.count<=300000 else{
                cells.removeValue(forKey:source.cell);continue
            }
            if cells[source.cell]?.revision==source.revision{continue}
            var portals=[V15RetailPortal]()
            var seen=Set<String>()
            for index in stride(from:0,to:source.vertices.count,by:3){
                guard let record=V15RetailMassingRecord(source.vertices[index],source.vertices[index+1],source.vertices[index+2]) else{continue}
                // A stable subset of shop-classified building records, not
                // every window or building. No external POI/brand association.
                guard record.id%5==0 else{continue}
                for face in V15RetailFacade.allCases{
                    guard let portal=record.portal(face,cell:source.cell),seen.insert(portal.id).inserted else{continue}
                    portals.append(portal)
                    if portals.count>=Self.maximumPortalsPerCell{break}
                }
                if portals.count>=Self.maximumPortalsPerCell{break}
            }
            cells[source.cell] = .init(revision:source.revision,portals:portals.sorted{$0.id<$1.id})
        }
    }
    /// Discovery markers are not an entry authorization or a route proof.
    func nearby(x:Double,z:Double,installed:Set<V15RetailPortalCell>,radius:Double=48,limit:Int=12)->[V15RetailPortal]{
        guard let cell=V15RetailPortalCell.at(x:x,z:z),
              radius.isFinite,(1...64).contains(radius),(1...24).contains(limit) else{return []}
        var byID=[String:V15RetailPortal]()
        for dx in Int32(-1)...1{
            for dz in Int32(-1)...1{
                let key=V15RetailPortalCell(x:cell.x+dx,z:cell.z+dz)
                guard installed.contains(key),let entry=cells[key] else{continue}
                for portal in entry.portals{
                    guard let approach=portal.approachCell,installed.contains(approach),
                          portal.distance(x:x,z:z)<=radius else{continue}
                    if let previous=byID[portal.id]{
                        if previous.cell.x<portal.cell.x ||
                           (previous.cell.x==portal.cell.x && previous.cell.z<=portal.cell.z){continue}
                    }
                    byID[portal.id]=portal
                }
            }
        }
        return Array(byID.values.sorted{
            let a=$0.distance(x:x,z:z),b=$1.distance(x:x,z:z)
            return a==b ? $0.id<$1.id:a<b
        }.prefix(limit))
    }
    func candidates(x:Double,z:Double,ground:Double,installed:Set<V15RetailPortalCell>)->[V15RetailPortal]{
        guard let cell=V15RetailPortalCell.at(x:x,z:z),ground.isFinite else{return []}
        var seen=Set<String>()
        var result=[V15RetailPortal]()
        for dx in Int32(-1)...1{
            for dz in Int32(-1)...1{
                let key=V15RetailPortalCell(x:cell.x+dx,z:cell.z+dz)
                guard installed.contains(key),let entry=cells[key] else{continue}
                for portal in entry.portals{
                    guard let approach=portal.approachCell,installed.contains(approach),
                          portal.near(x:x,z:z,ground:ground),
                          seen.insert(portal.id).inserted else{continue}
                    result.append(portal)
                }
            }
        }
        return result.sorted{
            let a=$0.distance(x:x,z:z),b=$1.distance(x:x,z:z)
            return a==b ? $0.id<$1.id:a<b
        }
    }
}
struct V15RetailEntranceEvidence:Equatable{
    let portal:V15RetailPortal
    let epoch,frame:UInt64
    let observedAt:Double
    var valid:Bool{
        portal.valid && epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0
    }
    func fresh(now:Double,epoch:UInt64)->Bool{
        valid && self.epoch==epoch && now.isFinite && now>=observedAt && now-observedAt<=1.25
    }
}
struct V15InteriorActionIntent:Equatable{
    let generation:UInt64
    let portalID:String?
    var lodgingToken:String?=nil
}

struct V15RetailDiscoveryEvidence:Equatable{
    let portals:[V15RetailPortal]
    let epoch,frame:UInt64
    let observedAt:Double
    var valid:Bool{
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0 &&
        !portals.isEmpty && portals.count<=8 &&
        Set(portals.map{$0.id}).count==portals.count &&
        portals.allSatisfy{$0.valid}
    }
    func fresh(now:Double,epoch:UInt64)->Bool{
        valid && self.epoch==epoch && now.isFinite && now>=observedAt &&
        now-observedAt<=1.5
    }
    func nearest(x:Double,z:Double)->V15RetailPortal?{
        guard x.isFinite,z.isFinite else{return nil}
        return portals.filter{$0.distance(x:x,z:z)<=64}.min{
            let a=$0.distance(x:x,z:z),b=$1.distance(x:x,z:z)
            return a==b ? $0.id<$1.id:a<b
        }
    }
}
struct V15RetailBearing:Equatable{
    let meters:Double
    let radians:Double
    init?(portal:V15RetailPortal,x:Double,z:Double,heading:Double){
        guard portal.valid,x.isFinite,z.isFinite,heading.isFinite else{return nil}
        let dx=portal.approachX-x,dz=portal.approachZ-z
        let length=hypot(dx,dz)
        guard length.isFinite,length<=64 else{return nil}
        meters=length
        let angle=length<0.05 ? 0:atan2(dx,-dz)-heading
        radians=atan2(sin(angle),cos(angle))
    }
}
