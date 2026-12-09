import Foundation

final class V15LumenStore {
    static let maximumBytes=32*1024
    private let url:URL
    private(set) var protected=false
    init(url:URL){self.url=url}
    func load(catalog:V15LumenCatalog)throws->V15LumenProfile {
        guard FileManager.default.fileExists(atPath:url.path) else{return .init()}
        do{
            let meta=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard meta.isRegularFile==true,let size=meta.fileSize,
                  (1...Self.maximumBytes).contains(size) else{throw V15LumenFault.capacity}
            let bytes=try Data(contentsOf:url)
            guard (1...Self.maximumBytes).contains(bytes.count) else{throw V15LumenFault.capacity}
            let profile=try JSONDecoder().decode(V15LumenProfile.self,from:bytes)
            guard profile.valid(catalog:catalog) else{throw V15LumenFault.profile}
            return profile
        }catch{
            protected=true
            throw error
        }
    }
    func save(_ profile:V15LumenProfile,catalog:V15LumenCatalog)throws{
        guard !protected else{throw V15LumenFault.protectedSave}
        guard profile.valid(catalog:catalog) else{throw V15LumenFault.profile}
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        let bytes=try encoder.encode(profile)
        guard bytes.count<=Self.maximumBytes else{throw V15LumenFault.capacity}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),
                                                withIntermediateDirectories:true)
        try bytes.write(to:url,options:.atomic)
    }
}
enum V15LumenAction: Equatable {
    case begin, glyph(V15LumenGlyph), undo, clear, review, hint, reveal, next
}
struct V15LumenSnapshot: Equatable {
    let profile:V15LumenProfile
    let challenge:V15LumenChallenge?
    var round:V15LumenRound? {
        guard let session=profile.session,let challenge,
              challenge.rounds.indices.contains(session.index) else{return nil}
        return challenge.rounds[session.index]
    }
    var partnerScore:Int {
        guard let session=profile.session,let challenge else{return 0}
        return challenge.rounds.prefix(session.results.count).reduce(0){$0+$1.partnerScore}
    }
    var canReveal:Bool {
        guard let session=profile.session,let round else{return false}
        return session.phase == .arrange && session.answer.count==round.pattern.count
    }
}
final class V15LumenRuntime {
    let catalog:V15LumenCatalog
    private let store:V15LumenStore
    private(set) var profile:V15LumenProfile
    init(catalog:V15LumenCatalog,store:V15LumenStore)throws {
        self.catalog=catalog
        self.store=store
        profile=try store.load(catalog:catalog)
    }
    var snapshot:V15LumenSnapshot {
        .init(profile:profile,challenge:profile.session.flatMap{catalog.challenge($0.challengeID)})
    }
    private func commit(_ candidate:V15LumenProfile)throws{
        guard candidate != profile else{return}
        guard profile.revision<1_000_000_000 else{throw V15LumenFault.capacity}
        var next=candidate
        next.revision=profile.revision+1
        try store.save(next,catalog:catalog)
        profile=next
    }
    func equip(_ tool:V15LumenTool)throws{
        guard profile.session==nil else{throw V15LumenFault.phase}
        guard profile.tools.contains(tool) else{throw V15LumenFault.locked}
        var next=profile
        next.equipped=tool
        try commit(next)
    }
    func start(_ id:String)throws{
        guard profile.session==nil else{throw V15LumenFault.phase}
        guard let challenge=catalog.challenge(id) else{throw V15LumenFault.unavailable}
        guard challenge.required<=profile.distinctCompletions else{throw V15LumenFault.locked}
        var next=profile
        next.session = .init(challengeID:id,tool:profile.equipped)
        try commit(next)
    }
    func close()throws{
        var next=profile
        next.session=nil
        try commit(next)
    }
    func preferences(reducedMotion:Bool,showHints:Bool)throws{
        var next=profile
        next.reducedMotion=reducedMotion
        next.showHints=showHints
        try commit(next)
    }
    func apply(_ action:V15LumenAction)throws{
        guard var session=profile.session,let challenge=catalog.challenge(session.challengeID) else{
            throw V15LumenFault.phase
        }
        let accepted:Bool
        switch action{
        case .begin:accepted=session.begin(challenge:challenge)
        case .glyph(let glyph):accepted=session.append(glyph,challenge:challenge)
        case .undo:accepted=session.undo()
        case .clear:accepted=session.clear()
        case .review:accepted=session.review(challenge:challenge)
        case .hint:
            guard session.energy>0 else{throw V15LumenFault.resource}
            accepted=session.hint(challenge:challenge)
        case .reveal:accepted=session.reveal(challenge:challenge)
        case .next:accepted=session.next(challenge:challenge)
        }
        guard accepted else{throw V15LumenFault.phase}
        var next=profile
        next.session=session
        if session.phase == .complete && profile.session?.phase != .complete{
            next.record(session,challenge:challenge)
        }
        try commit(next)
    }
}
enum V15LumenOutcome: String {
    case ahead, tied, behind
    static func evaluate(player:Int,partner:Int)->Self{
        player==partner ? .tied:player>partner ? .ahead:.behind
    }
    var chinese:String{
        switch self{
        case .ahead:return "领先"
        case .tied:return "并列"
        case .behind:return "完成挑战"
        }
    }
    var title:String{
        switch self{
        case .ahead:return "Ahead"
        case .tied:return "Tied"
        case .behind:return "Challenge completed"
        }
    }
}
