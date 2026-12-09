import Foundation

enum V15StreetLumenPhase:String,Equatable {
    case preview, arrange, result
}
struct V15StreetLumenRound:Equatable {
    let site:V15StreetLumenSite
    let epoch:UInt64
    private(set) var phase:V15StreetLumenPhase = .preview
    private(set) var answer:[V15LumenGlyph]=[]
    private(set) var energy=2
    private(set) var reviews=0
    var score:Int {
        zip(answer,site.pattern).filter{$0.0==$0.1}.count*10
    }
    var complete:Bool {answer.count==site.pattern.count}
    mutating func begin()->Bool{
        guard phase == .preview else{return false}
        phase = .arrange
        return true
    }
    mutating func append(_ glyph:V15LumenGlyph)->Bool{
        guard phase == .arrange,!complete else{return false}
        answer.append(glyph)
        return true
    }
    mutating func undo()->Bool{
        guard phase == .arrange,!answer.isEmpty else{return false}
        answer.removeLast()
        return true
    }
    mutating func review()->Bool{
        guard phase == .arrange else{return false}
        answer=[]
        reviews=min(1000,reviews+1)
        phase = .preview
        return true
    }
    mutating func hint()->Bool{
        guard phase == .arrange,energy>0,!complete else{return false}
        energy-=1
        answer.append(site.pattern[answer.count])
        return true
    }
    mutating func finish()->Bool{
        guard phase == .arrange,complete else{return false}
        phase = .result
        return true
    }
}
struct V15StreetLumenRecord:Codable,Equatable,Identifiable {
    let id:String
    var best:Int
    var completions:Int
    var ahead:Int
    var valid:Bool {
        V15ActivityRules.token(id) && (0...60).contains(best) && best%10==0 &&
        (1...10000).contains(completions) && (0...completions).contains(ahead)
    }
}
struct V15StreetLumenProfile:Codable,Equatable {
    var schema=1
    var revision:UInt64=0
    var records:[V15StreetLumenRecord]=[]
    var valid:Bool {
        schema==1 && revision<=1_000_000_000 && records.count<=64 &&
        Set(records.map{$0.id}).count==records.count && records.allSatisfy{$0.valid}
    }
    mutating func record(_ round:V15StreetLumenRound)->Bool{
        guard round.phase == .result,round.site.valid,revision<1_000_000_000 else{return false}
        let ahead=round.score>round.site.referenceScore ? 1:0
        if let index=records.firstIndex(where:{$0.id==round.site.id}){
            var record=records[index]
            record.best=max(record.best,round.score)
            if record.completions<10000{
                record.completions+=1
                record.ahead+=ahead
            }
            records[index]=record
        }else{
            guard records.count<64 else{return false}
            records.append(.init(id:round.site.id,best:round.score,completions:1,ahead:ahead))
            records.sort{$0.id<$1.id}
        }
        revision+=1
        return valid
    }
}
enum V15StreetLumenAction:Equatable {
    case begin, glyph(V15LumenGlyph), undo, review, hint, submit
}
extension V15StreetLumenRound {
    var actions:[V15StreetLumenAction]{
        switch phase{
        case .preview:return [.begin]
        case .arrange:
            var output:[V15StreetLumenAction]=[]
            if !complete{
                output=V15LumenGlyph.allCases.map{.glyph($0)}
                if energy>0{output.append(.hint)}
            }
            if !answer.isEmpty{output.append(.undo)}
            output.append(.review)
            if complete{output.append(.submit)}
            return output
        case .result:return []
        }
    }
}
enum V15StreetLumenFault:Error {
    case invalid, capacity, protectedSave, unavailable
}
final class V15StreetLumenStore {
    static let maximumBytes=16*1024
    private let url:URL
    private var protected=false
    init(url:URL){self.url=url}
    func load()throws->V15StreetLumenProfile{
        guard FileManager.default.fileExists(atPath:url.path) else{return .init()}
        do{
            let meta=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard meta.isRegularFile==true,let size=meta.fileSize,
                  (1...Self.maximumBytes).contains(size) else{throw V15StreetLumenFault.capacity}
            let data=try Data(contentsOf:url)
            guard data.count<=Self.maximumBytes else{throw V15StreetLumenFault.capacity}
            let value=try JSONDecoder().decode(V15StreetLumenProfile.self,from:data)
            guard value.valid else{throw V15StreetLumenFault.invalid}
            return value
        }catch{protected=true;throw error}
    }
    func save(_ value:V15StreetLumenProfile)throws{
        guard !protected else{throw V15StreetLumenFault.protectedSave}
        guard value.valid else{throw V15StreetLumenFault.invalid}
        let data=try JSONEncoder().encode(value)
        guard data.count<=Self.maximumBytes else{throw V15StreetLumenFault.capacity}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
}
final class V15StreetLumenRuntime {
    let catalog:V15StreetLumenCatalog
    private let store:V15StreetLumenStore
    private var gate=V15StreetLumenGate()
    private(set) var round:V15StreetLumenRound?
    private(set) var profile:V15StreetLumenProfile
    init(catalog:V15StreetLumenCatalog,store:V15StreetLumenStore)throws{
        self.catalog=catalog
        self.store=store
        profile=try store.load()
    }
    func observe(_ sample:V13VisitSample,now:Double,eligible:Bool){
        gate.observe(sample,catalog:catalog,now:now,eligible:eligible)
        validate(now:now)
    }
    func validate(now:Double){
        guard let round,round.phase != .result else{return}
        if let presence=gate.current(now:now,entering:false),
           presence.siteID==round.site.id,presence.epoch==round.epoch{return}
        self.round=nil
    }
    func available(now:Double)->V15StreetLumenSite?{
        guard round==nil,let presence=gate.current(now:now,entering:true) else{return nil}
        return catalog.site(presence.siteID)
    }
    func begin(now:Double)->Bool{
        guard let site=available(now:now),let presence=gate.current(now:now,entering:true) else{return false}
        round = .init(site:site,epoch:presence.epoch)
        return true
    }
    func apply(_ action:V15StreetLumenAction,now:Double)throws{
        validate(now:now)
        guard var next=round,next.phase != .result else{throw V15StreetLumenFault.unavailable}
        let accepted:Bool
        switch action{
        case .begin:accepted=next.begin()
        case .glyph(let glyph):accepted=next.append(glyph)
        case .undo:accepted=next.undo()
        case .review:accepted=next.review()
        case .hint:accepted=next.hint()
        case .submit:accepted=next.finish()
        }
        guard accepted else{throw V15StreetLumenFault.unavailable}
        if next.phase == .result{
            var updated=profile
            guard updated.record(next) else{throw V15StreetLumenFault.capacity}
            try store.save(updated)
            profile=updated
        }
        round=next
    }
    func close(){round=nil;gate.invalidate()}
    func invalidate(){gate.invalidate();round=nil}
}
