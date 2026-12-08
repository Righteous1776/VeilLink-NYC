import Foundation

/// Original game domains, not parcels or real-world geographic coordinates.
/// Registration is not activation; only verified assets may be published.
enum V15VenueKind:String,Codable,CaseIterable{
    case motorsport,spaceExploration,arcade,exhibition,recreation,sports
}
struct V15VenueBounds:Codable,Equatable{
    let minX,minZ,maxX,maxZ:Double
    var valid:Bool{
        [minX,minZ,maxX,maxZ].allSatisfy{$0.isFinite && abs($0)<=50000} &&
        maxX>minX && maxZ>minZ && maxX-minX<=10000 && maxZ-minZ<=10000
    }
    func contains(x:Double,z:Double)->Bool{x.isFinite && z.isFinite && x>=minX && x<maxX && z>=minZ && z<maxZ}
    func overlaps(_ b:Self)->Bool{minX<b.maxX && b.minX<maxX && minZ<b.maxZ && b.minZ<maxZ}
}
struct V15Venue:Codable,Equatable{
    let id:String
    let kind:V15VenueKind
    let domain:String
    let bounds:V15VenueBounds
    let entranceX,entranceZ:Double
    let assets:[String]
    let budgetBytes:Int
    var valid:Bool{
        func token(_ s:String)->Bool{!s.isEmpty && s.utf8.count<=80 && s.utf8.allSatisfy{(97...122).contains($0)||(48...57).contains($0)||$0==45}}
        return token(id) && token(domain) && domain.hasPrefix("fictional-") &&
        bounds.valid && bounds.contains(x:entranceX,z:entranceZ) &&
        !assets.isEmpty && assets.count<=128 && Set(assets).count==assets.count &&
        assets.allSatisfy(token) && (1...64*1024*1024).contains(budgetBytes)
    }
}
struct V15VenueRegistry{
    enum Invalid:Error{case manifest}
    private let venues:[String:V15Venue]
    init(_ list:[V15Venue])throws{
        guard list.count<=128 else{throw Invalid.manifest}
        var next=[String:V15Venue]()
        for v in list{
            guard v.valid,next[v.id]==nil,!next.values.contains(where:{$0.domain==v.domain && $0.bounds.overlaps(v.bounds)}) else{throw Invalid.manifest}
            next[v.id]=v
        }
        venues=next
    }
    func candidate(id:String)->V15Venue?{venues[id]}
    /// Caller supplies validated asset sizes, not just filenames.
    func eligible(id:String,verifiedAssets:[String:Int],terrainReady:Bool,entranceReady:Bool)->Bool{
        guard let v=venues[id],terrainReady,entranceReady else{return false}
        var total=0
        for a in v.assets{
            guard let bytes=verifiedAssets[a],bytes>0,bytes<=v.budgetBytes-total else{return false}
            total+=bytes
        }
        return true
    }
}
