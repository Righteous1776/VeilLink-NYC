import Foundation

// Source-backed landmark centers are display/visit targets, not door entrances.
struct V13Landmark:Identifiable,Equatable {
    let id:String
    let x,z:Double
    var title:String{id.replacingOccurrences(of:"-",with:" ").replacingOccurrences(of:"_",with:" ").capitalized}
    func distance(x px:Double,z pz:Double)->Double{hypot(px-x,pz-z)}
}
struct V13VisitSample:Equatable {
    let epoch,frame:UInt64
    let x,z,speed:Double
    let mode:String
    let indoors:Bool
    var pavilionUsed:UInt32=0
    var indoorDiscovery:V15IndoorDiscovery?=nil
    var gameStatus:V15GameStatusObservation?=nil
    var ground:Bool{!indoors && ["walk","sedan","bicycle","motorcycle"].contains(mode) && x.isFinite && z.isFinite && speed.isFinite && abs(x)<=1e6 && abs(z)<=1e6}
}
/// Discrete fictional game status evidence. The simulation already owns
/// physical contact; this does not infer impact force or real-world injury.
struct V15GameStatusObservation:Equatable {
    enum Contact:Equatable {
        case clear
        case blocked
    }
    let contact:Contact
    let gameSeconds:Double
    var valid:Bool{
        gameSeconds.isFinite && gameSeconds>=0
    }
}
struct V13Destination:Codable,Equatable {
    let x,z:Double
    var valid:Bool{x.isFinite && z.isFinite && abs(x)<=1e6 && abs(z)<=1e6}
}
enum V13MissionKind:String,Codable,CaseIterable {case taxi,tour
    var title:String{self == .taxi ? "Taxi service":"City tour"}
    var reward:Int{self == .taxi ? 80:120}
}
struct V13Mission:Codable,Equatable {
    let kind:V13MissionKind
    let stops:[String]
    var stage=0
    var valid:Bool{
        stops.count==(kind == .taxi ? 2:3) && Set(stops).count==stops.count &&
        stops.allSatisfy(V13PlayerProfile.validID) && stops.indices.contains(stage)
    }
    var target:String{stops[stage]}
}
/// Fictional game-space discovery identity, not a real address or route.
/// Only the completed authored interior frame produces an observation.
struct V15IndoorDiscovery:Codable,Equatable,Hashable {
    enum Kind:String,Codable,CaseIterable{case pavilion,market}
    let kind:Kind
    let id:String
    static let pavilion=Self(kind:.pavilion,id:"pavilion")
    static func market(_ id:String)->Self?{
        let value=Self(kind:.market,id:id)
        return value.valid ? value:nil
    }
    var valid:Bool{
        switch kind{
        case .pavilion:return id=="pavilion"
        case .market:
            guard id.utf8.count<=24 else{return false}
            let fields=id.split(separator:"-",omittingEmptySubsequences:false)
            guard fields.count==3,fields[0]=="market",
                  let building=UInt32(fields[1]),building<=16777215,
                  let face=UInt8(fields[2]),face<=3 else{return false}
            // Canonical spelling prevents multiple IDs for the same
            // authored entrance, including leading zeros and signs.
            return id=="market-\(building)-\(face)"
        }
    }
    static func observed(layout:Int?,directMarket:Bool,portal:String?,authored:Bool)->Self?{
        guard authored,layout==15 else{return nil}
        if directMarket{
            guard let portal else{return nil}
            return market(portal)
        }
        guard portal==nil else{return nil}
        return pavilion
    }
}
struct V15IndoorDiscoveryBook:Codable,Equatable {
    static let capacity=256
    private(set) var sites:[V15IndoorDiscovery]=[]
    var valid:Bool{
        sites.count<=Self.capacity && sites.allSatisfy(\.valid) &&
            Set(sites).count==sites.count
    }
    var marketCount:Int{sites.filter{$0.kind == .market}.count}
    var pavilionVisited:Bool{sites.contains(.pavilion)}
    @discardableResult mutating func record(_ site:V15IndoorDiscovery)->Bool{
        guard valid,site.valid,!sites.contains(site),sites.count<Self.capacity else{return false}
        sites.append(site)
        return true
    }
}
struct V13PlayerProfile:Codable,Equatable {
    var schema=1
    var visited:[String]=[]
    var taxiCompleted=0,tourCompleted=0,photos=0,credits=0
    var pavilionActivities:UInt32=0
    // Optional so schema-1 saves written before V15 remain readable.
    var indoorDiscoveries:V15IndoorDiscoveryBook?
    var waypoint:V13Destination?
    var mission:V13Mission?
    static let maxCount=100_000
    static func validID(_ id:String)->Bool{!id.isEmpty && id.utf8.count<=128 && !id.unicodeScalars.contains{CharacterSet.controlCharacters.contains($0)}}
    var valid:Bool{
        schema==1 && visited.count<=256 && Set(visited).count==visited.count && visited.allSatisfy(Self.validID) &&
        [taxiCompleted,tourCompleted,photos,credits].allSatisfy{(0...Self.maxCount).contains($0)} &&
        pavilionActivities<32 && (indoorDiscoveries?.valid ?? true) && (waypoint?.valid ?? true) && (mission?.valid ?? true)
    }
    var achievements:[String]{
        var result=[String]()
        if !visited.isEmpty{result.append("First discovery")}
        if visited.count>=5{result.append("Urban explorer")}
        if taxiCompleted>0{result.append("First fare")}
        if tourCompleted>0{result.append("City guide")}
        if photos>0{result.append("First photograph")}
        if pavilionActivities==31{result.append("Pavilion curator")}
        if (indoorDiscoveries?.marketCount ?? 0) >= 1{result.append("Market explorer")}
        if (indoorDiscoveries?.marketCount ?? 0) >= 5{result.append("Neighborhood explorer")}
        return result
    }
    mutating func begin(_ kind:V13MissionKind,stops:[String])->Bool{
        guard mission==nil else{return false}
        let next=V13Mission(kind:kind,stops:stops)
        guard next.valid else{return false}
        mission=next;return true
    }
    // Progress can only originate from a completed scene sample. Taxi
    // requires a stopped sedan at both stops; tour requires ground travel.
    // Landmarks are coarse access zones, not reconstructed passenger doors.
    mutating func observe(_ sample:V13VisitSample,landmarks:[V13Landmark])->Bool{
        guard sample.ground else{return false}
        let before=self
        if let near=landmarks.filter({$0.distance(x:sample.x,z:sample.z)<=65}).min(by:{
            let a=$0.distance(x:sample.x,z:sample.z),b=$1.distance(x:sample.x,z:sample.z)
            return a==b ? $0.id<$1.id:a<b
        }),!visited.contains(near.id),visited.count<256,Self.validID(near.id){
            visited.append(near.id);visited.sort()
        }
        if var active=mission,active.valid,let target=landmarks.first(where:{$0.id==active.target}),
           target.distance(x:sample.x,z:sample.z)<=65,
           (active.kind == .tour || (sample.mode=="sedan" && abs(sample.speed)<=1.0)){
            if active.stage+1<active.stops.count{
                active.stage+=1;mission=active
            }else{
                if active.kind == .taxi{taxiCompleted=min(Self.maxCount,taxiCompleted+1)}
                else{tourCompleted=min(Self.maxCount,tourCompleted+1)}
                credits=min(Self.maxCount,credits+active.kind.reward)
                mission=nil
            }
        }
        return self != before
    }
    mutating func recordPavilion(_ used:UInt32){if used<32{pavilionActivities |= used}}
    /// The map model owns frame high-water and profile persistence.
    /// A direct market does not earn unrelated pavilion tour activities.
    @discardableResult mutating func observeInterior(_ sample:V13VisitSample)->Bool{
        guard sample.indoors,sample.mode=="walk",sample.epoch>0,sample.frame>0,
              sample.x.isFinite,sample.z.isFinite,sample.speed.isFinite,abs(sample.speed)<=0.01
        else{return false}
        let before=self
        if sample.indoorDiscovery?.kind != .market{recordPavilion(sample.pavilionUsed)}
        if let site=sample.indoorDiscovery,site.valid{
            var book=indoorDiscoveries ?? .init()
            if book.record(site){indoorDiscoveries=book}
        }
        return self != before
    }
    mutating func recordPhoto(){photos=min(Self.maxCount,photos+1)}
}
// Personal progression is deliberately separate from exact-build V3 world
// continuation. Atomic writes, bounded reads and fail-closed unknown schemas;
// the old profile is never overwritten by a fresh fallback after corruption.
final class V13ProfileStore {
    enum Fault:Error{case invalid,oversized,protected}
    private let url:URL
    private(set) var protected=false
    init(url:URL){self.url=url}
    func load()throws->V13PlayerProfile{
        guard FileManager.default.fileExists(atPath:url.path) else{return .init()}
        do{
            guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=128*1024 else{throw Fault.oversized}
            let data=try Data(contentsOf:url)
            guard data.count<=128*1024 else{throw Fault.oversized}
            let p=try JSONDecoder().decode(V13PlayerProfile.self,from:data)
            guard p.valid else{throw Fault.invalid}
            return p
        }catch{protected=true;throw error}
    }
    func save(_ profile:V13PlayerProfile)throws{
        guard !protected else{throw Fault.protected}
        guard profile.valid else{throw Fault.invalid}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let data=try encoder.encode(profile)
        guard data.count<=128*1024 else{throw Fault.oversized}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
}
