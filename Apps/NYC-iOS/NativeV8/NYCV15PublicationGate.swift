import Foundation

/// Immutable decoded pack identity (not a cryptographic release signature).
struct V15CellRevision:Equatable{
    let massing,ground:String
}
enum V15PublicationGate{
    static func pairs<K:Hashable>(massing:[K:String],ground:[K:String])->[K:V15CellRevision]{
        var result=[K:V15CellRevision]()
        for (id,m) in massing{if let g=ground[id]{result[id]=V15CellRevision(massing:m,ground:g)}}
        return result
    }
    static func matching<K:Hashable>(expected:[K:V15CellRevision],installed:[K:V15CellRevision])->Set<K>{
        Set(expected.compactMap{(k,v) in installed[k]==v ? k:nil})
    }
    /// Compare each actually submitted visual layer independently. A cell
    /// can have one visual layer ready before its new complete contact pair.
    /// Missing layers do not themselves authorize contact or imply a mismatch.
    static func hasStale<K:Hashable>(massing:[K:String],ground:[K:String],installed:[K:V15CellRevision])->Bool{
        installed.contains { id, contact in
            massing[id].map{$0 != contact.massing} == true ||
            ground[id].map{$0 != contact.ground} == true
        }
    }
}


/// Bounded continuity is presentation-only. It never grants a new
/// scene proof, simulation ownership, or a missing collision receipt.
/// No fallback across an epoch, an interior, a memory/thermal trim,
/// or a conflicting revision. All current physical cells must already
/// exist in both the committed visual generation and native owner.
struct V15MassingContinuity {
    static let maximumHoldSeconds=0.25
    private(set) var started:Double?
    private(set) var lastSample:Double?
    private(set) var expired=false

    mutating func reset(){self=Self()}

    /// A failed eligibility check does not restart the hold window.
    /// A regressed or nonfinite time invalidates it until exact publish.
    mutating func window(now:Double)->Bool{
        guard !expired,now.isFinite,now>=0,
              lastSample.map({now >= $0}) ?? true else{
            expired=true;return false
        }
        lastSample=now
        if started==nil{started=now}
        guard let started,now-started<=Self.maximumHoldSeconds else{
            expired=true;return false
        }
        return true
    }

    static func eligible<K:Hashable>(
        epoch:UInt64,committedEpoch:UInt64?,hasProof:Bool,
        pressure:UInt32,thermal:Int,diagnostic:Bool,physicsHealthy:Bool,
        physical:Set<K>,desiredNear:[K:String],desiredFar:[K:String],
        committedNear:[K:String],committedFar:[K:String],
        desiredGround:[K:String],installed:[K:V15CellRevision]
    )->Bool{
        guard epoch==committedEpoch,hasProof,pressure==0,(0...1).contains(thermal),
              !diagnostic,physicsHealthy,!physical.isEmpty,!committedNear.isEmpty else{return false}
        // A shared cell with a different authored revision cannot be
        // drawn from the old aggregate, even outside physics coverage.
        guard desiredNear.allSatisfy({id,revision in
            committedNear[id].map{$0==revision} ?? true
        }),desiredFar.allSatisfy({id,revision in
            committedFar[id].map{$0==revision} ?? true
        }) else{return false}
        for id in physical{
            guard let mass=desiredNear[id],let ground=desiredGround[id],
                  committedNear[id]==mass,
                  installed[id]==V15CellRevision(massing:mass,ground:ground)
            else{return false}
        }
        return true
    }
}
