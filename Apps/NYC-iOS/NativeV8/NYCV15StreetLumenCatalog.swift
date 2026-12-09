import Foundation

/// A location-based art contest, independent of the pedestrian simulation.
struct V15StreetLumenSite:Equatable,Identifiable {
    let id:String
    let landmark:V13Landmark
    let partner:V15LumenPartner
    let pattern:[V15LumenGlyph]
    let reference:[V15LumenGlyph]
    var valid:Bool {
        V15ActivityRules.token(id) && V13PlayerProfile.validID(landmark.id) &&
        landmark.x.isFinite && landmark.z.isFinite &&
        abs(landmark.x)<=1e6 && abs(landmark.z)<=1e6 &&
        (3...6).contains(pattern.count) && reference.count==pattern.count
    }
    var referenceScore:Int {
        zip(pattern,reference).filter{$0.0==$0.1}.count*10
    }
}
struct V15StreetLumenCatalog {
    let sites:[V15StreetLumenSite]
    init(landmarks:[V13Landmark]){
        let sorted=landmarks.filter{
            V13PlayerProfile.validID($0.id) && $0.x.isFinite && $0.z.isFinite &&
            abs($0.x)<=1e6 && abs($0.z)<=1e6
        }.sorted{$0.id<$1.id}
        var seen=Set<String>()
        var chosen=[V13Landmark]()
        for landmark in sorted {
            guard seen.insert(landmark.id).inserted else{continue}
            if chosen.allSatisfy({$0.distance(x:landmark.x,z:landmark.z)>150}){
                chosen.append(landmark)
            }
            if chosen.count==12{break}
        }
        let patterns:[[V15LumenGlyph]]=[
            [.sun,.moon,.wave],
            [.star,.leaf,.diamond,.moon],
            [.wave,.sun,.star,.leaf,.diamond],
            [.leaf,.moon,.sun,.wave,.star,.diamond]
        ]
        sites=chosen.enumerated().map{index,landmark in
            let pattern=patterns[index%patterns.count]
            var reference=pattern
            reference[index%pattern.count]=V15LumenGlyph.allCases.first{$0 != pattern[index%pattern.count]} ?? .sun
            return .init(id:"lumen-"+Self.key(landmark.id),landmark:landmark,
                partner:V15LumenPartner.allCases[index%V15LumenPartner.allCases.count],
                pattern:pattern,reference:reference)
        }.filter{$0.valid}
    }
    private static func key(_ value:String)->String{
        var hash:UInt64=14695981039346656037
        for byte in value.utf8{hash=(hash ^ UInt64(byte)) &* 1099511628211}
        return String(hash,radix:16)
    }
    func site(_ id:String)->V15StreetLumenSite?{sites.first{$0.id==id}}
    func nearest(x:Double,z:Double)->V15StreetLumenSite?{
        guard x.isFinite,z.isFinite else{return nil}
        return sites.min{
            let a=$0.landmark.distance(x:x,z:z),b=$1.landmark.distance(x:x,z:z)
            return a==b ? $0.id<$1.id:a<b
        }
    }
}
struct V15StreetLumenPresence:Equatable {
    let siteID:String
    let distance:Double
    let epoch:UInt64
    let frame:UInt64
    let observedAt:Double
    var valid:Bool {
        V15ActivityRules.token(siteID) && distance.isFinite && distance>=0 &&
        epoch>0 && frame>0 && observedAt.isFinite && observedAt>=0
    }
}
struct V15StreetLumenGate {
    static let entryRadius=35.0
    static let retentionRadius=45.0
    private(set) var presence:V15StreetLumenPresence?
    private var epoch:UInt64=0
    private var frame:UInt64=0
    mutating func observe(_ sample:V13VisitSample,catalog:V15StreetLumenCatalog,now:Double,eligible:Bool){
        guard sample.epoch>0,sample.frame>0,now.isFinite,now>=0,
              sample.epoch>=epoch else{return}
        if sample.epoch==epoch && sample.frame<=frame{return}
        epoch=sample.epoch
        frame=sample.frame
        guard eligible,sample.ground,sample.mode=="walk",abs(sample.speed)<=0.8,
              let site=catalog.nearest(x:sample.x,z:sample.z) else{
            presence=nil;return
        }
        let distance=site.landmark.distance(x:sample.x,z:sample.z)
        guard distance<=Self.retentionRadius else{presence=nil;return}
        let candidate=V15StreetLumenPresence(siteID:site.id,distance:distance,
            epoch:sample.epoch,frame:sample.frame,observedAt:now)
        presence=candidate.valid ? candidate:nil
    }
    func current(now:Double,entering:Bool)->V15StreetLumenPresence?{
        guard let presence,now.isFinite,now>=presence.observedAt,
              now-presence.observedAt<=1.5,
              presence.distance<=(entering ? Self.entryRadius:Self.retentionRadius) else{return nil}
        return presence
    }
    mutating func invalidate(){presence=nil}
}
