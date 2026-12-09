import Foundation

struct V15LumenRoundSummary: Equatable, Identifiable {
    let id: Int
    let correct: Int
    let total: Int
    let partnerCorrect: Int
    let answer: [V15LumenGlyph]
    let pattern: [V15LumenGlyph]
    var perfect: Bool { correct == total }
    var fraction: Double { total > 0 ? Double(correct)/Double(total) : 0 }
}
struct V15LumenGlyphSummary: Equatable, Identifiable {
    let glyph: V15LumenGlyph
    let appearances: Int
    let matches: Int
    var id: String { glyph.rawValue }
    var fraction: Double { appearances > 0 ? Double(matches)/Double(appearances) : 0 }
}
struct V15LumenReport: Equatable {
    let rounds: [V15LumenRoundSummary]
    let glyphs: [V15LumenGlyphSummary]
    let hintsUsed: Int
    let reviews: Int
    let playerScore: Int
    let partnerScore: Int
    var correct: Int { rounds.reduce(0){$0+$1.correct} }
    var total: Int { rounds.reduce(0){$0+$1.total} }
    var fraction: Double { total > 0 ? Double(correct)/Double(total) : 0 }
    var perfectRounds: Int { rounds.filter{$0.perfect}.count }
    var outcome: V15LumenOutcome {
        .evaluate(player:playerScore,partner:partnerScore)
    }
    static func build(session:V15LumenSession,challenge:V15LumenChallenge)->Self? {
        guard session.phase == .complete,session.valid(challenge:challenge) else{return nil}
        let rounds=zip(session.results,challenge.rounds).enumerated().map { index,pair in
            V15LumenRoundSummary(id:index+1,correct:pair.0.score/10,
                total:pair.1.pattern.count,partnerCorrect:pair.1.partnerScore/10,
                answer:pair.0.answer,pattern:pair.1.pattern)
        }
        var seen=[V15LumenGlyph:Int]()
        var matched=[V15LumenGlyph:Int]()
        for round in rounds{
            for (answer,expected) in zip(round.answer,round.pattern){
                seen[expected,default:0]+=1
                if answer==expected{matched[expected,default:0]+=1}
            }
        }
        let glyphs=V15LumenGlyph.allCases.compactMap { glyph -> V15LumenGlyphSummary? in
            guard let count=seen[glyph],count>0 else{return nil}
            return .init(glyph:glyph,appearances:count,matches:matched[glyph,default:0])
        }
        return .init(rounds:rounds,glyphs:glyphs,hintsUsed:session.hintsUsed,
                     reviews:session.reviews,playerScore:session.score,
                     partnerScore:challenge.partnerTotal)
    }
}
