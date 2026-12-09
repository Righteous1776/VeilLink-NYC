import Foundation

enum V15LumenPhase: String, Codable {
    case preview, arrange, reveal, complete
}
struct V15LumenRoundRecord: Codable, Equatable {
    let answer: [V15LumenGlyph]
    let score: Int
    func valid(round:V15LumenRound)->Bool {
        answer.count==round.pattern.count &&
        score==zip(answer,round.pattern).filter{$0.0==$0.1}.count*10
    }
}
struct V15LumenSession: Codable, Equatable {
    let challengeID: String
    let tool: V15LumenTool
    private(set) var phase: V15LumenPhase = .preview
    private(set) var index = 0
    private(set) var energy = 3
    private(set) var answer: [V15LumenGlyph] = []
    private(set) var results: [V15LumenRoundRecord] = []
    private(set) var hintsUsed = 0
    private(set) var reviews = 0
    var score: Int { results.reduce(0){$0+$1.score} }

    func valid(challenge: V15LumenChallenge)->Bool {
        guard challenge.id==challengeID,
              challenge.rounds.indices.contains(index),
              (0...3).contains(energy), (0...3).contains(hintsUsed),
              hintsUsed+energy==3,
              (0...1000).contains(reviews),
              results.count<=challenge.rounds.count,
              zip(results,challenge.rounds).allSatisfy({$0.0.valid(round:$0.1)}),
              answer.count<=challenge.rounds[index].pattern.count else {return false}
        switch phase {
        case .preview:return answer.isEmpty && results.count==index
        case .arrange:return results.count==index
        case .reveal:return results.count==index+1 && answer==results.last?.answer
        case .complete:return index==challenge.rounds.count-1 &&
            results.count==challenge.rounds.count && answer==results.last?.answer
        }
    }
    mutating func begin(challenge:V15LumenChallenge)->Bool {
        guard phase == .preview,valid(challenge:challenge) else{return false}
        phase = .arrange
        return true
    }
    mutating func append(_ glyph:V15LumenGlyph,challenge:V15LumenChallenge)->Bool {
        guard phase == .arrange,valid(challenge:challenge),
              answer.count<challenge.rounds[index].pattern.count else{return false}
        answer.append(glyph)
        return true
    }
    mutating func undo()->Bool {
        guard phase == .arrange,!answer.isEmpty else{return false}
        answer.removeLast()
        return true
    }
    mutating func clear()->Bool {
        guard phase == .arrange,!answer.isEmpty else{return false}
        answer=[]
        return true
    }
    mutating func review(challenge:V15LumenChallenge)->Bool {
        guard phase == .arrange,valid(challenge:challenge) else{return false}
        phase = .preview
        answer=[]
        reviews=min(1000,reviews+1)
        return true
    }
    mutating func hint(challenge:V15LumenChallenge)->Bool {
        guard phase == .arrange,valid(challenge:challenge),energy>0,
              answer.count<challenge.rounds[index].pattern.count else{return false}
        energy-=1
        hintsUsed+=1
        answer.append(challenge.rounds[index].pattern[answer.count])
        return true
    }
    mutating func reveal(challenge:V15LumenChallenge)->Bool {
        guard phase == .arrange,valid(challenge:challenge),
              answer.count==challenge.rounds[index].pattern.count else{return false}
        let count=zip(answer,challenge.rounds[index].pattern).filter{$0.0==$0.1}.count
        results.append(.init(answer:answer,score:count*10))
        phase = index==challenge.rounds.count-1 ? .complete:.reveal
        return true
    }
    mutating func next(challenge:V15LumenChallenge)->Bool {
        guard phase == .reveal,valid(challenge:challenge),index+1<challenge.rounds.count else{return false}
        index+=1
        answer=[]
        phase = .preview
        return true
    }
}
struct V15LumenBest: Codable, Equatable, Identifiable {
    let id: String
    var score: Int
    var completions: Int
    var fewestHints: Int
    var wins: Int
    func valid(challenge:V15LumenChallenge)->Bool {
        id==challenge.id && (0...challenge.maximum).contains(score) && score%10==0 &&
        (1...10000).contains(completions) && (0...3).contains(fewestHints) &&
        (0...completions).contains(wins)
    }
}
struct V15LumenProfile: Codable, Equatable {
    var schema=1
    var revision:UInt64=0
    var equipped:V15LumenTool = .prism
    var records:[V15LumenBest]=[]
    var session:V15LumenSession?
    var reducedMotion=false
    var showHints=true
    var distinctCompletions:Int {records.count}
    var tools:[V15LumenTool] {
        V15LumenTool.allCases.filter{$0.requiredCompletions<=distinctCompletions}
    }
    func valid(catalog:V15LumenCatalog)->Bool {
        guard schema==1,revision<=1_000_000_000,
              records.count<=catalog.challenges.count,
              Set(records.map{$0.id}).count==records.count,
              records.allSatisfy({record in catalog.challenge(record.id).map{record.valid(challenge:$0)} ?? false}),
              tools.contains(equipped) else{return false}
        if let session {
            guard let challenge=catalog.challenge(session.challengeID),
                  challenge.required<=distinctCompletions,session.tool==equipped,
                  session.valid(challenge:challenge) else{return false}
            if session.phase == .complete {
                guard let record=records.first(where:{$0.id==challenge.id}),record.score>=session.score else{return false}
            }
        }
        return true
    }
    mutating func record(_ session:V15LumenSession,challenge:V15LumenChallenge) {
        guard session.phase == .complete,session.valid(challenge:challenge) else{return}
        let win=session.score>challenge.partnerTotal ? 1:0
        if let index=records.firstIndex(where:{$0.id==challenge.id}) {
            var current=records[index]
            current.score=max(current.score,session.score)
            current.fewestHints=min(current.fewestHints,session.hintsUsed)
            if current.completions<10000 {
                current.completions+=1
                current.wins+=win
            }
            records[index]=current
        }else{
            records.append(.init(id:challenge.id,score:session.score,completions:1,
                                 fewestHints:session.hintsUsed,wins:win))
            records.sort{$0.id<$1.id}
        }
    }
}
