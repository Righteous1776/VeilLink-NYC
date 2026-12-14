import Foundation

/// Shared presentation state graph. Clip availability is explicit; a request
/// for an unauthored clip is rejected rather than silently substituted.
enum V15AnimationFault:Error,Equatable {
    case invalidClip,invalidGraph,unsupported,invalidInput,sequenceLimit
}
enum V15AnimationClock: String,Codable,Equatable {
    case elapsed,travel
}
enum V15AnimationLoop: String,Codable,Equatable {
    case cycle,once
}
struct V15AnimationMarker:Codable,Equatable{
    let id:String
    let phase:Double
    var valid:Bool{
        V15AnimationSpec.token(id) && phase.isFinite && phase>0 && phase<=1
    }
}
struct V15AnimationSpec:Codable,Equatable{
    let id:String
    let duration:Double
    let clock:V15AnimationClock
    let loop:V15AnimationLoop
    let markers:[V15AnimationMarker]
    static func token(_ s:String)->Bool{
        (1...96).contains(s.utf8.count) && s.utf8.allSatisfy{
            (97...122).contains($0)||(48...57).contains($0)||$0==45||$0==95
        }
    }
    var valid:Bool{
        Self.token(id) && duration.isFinite && (0.1...60).contains(duration) &&
        markers.count<=16 && markers.allSatisfy(\.valid) &&
        Set(markers.map(\.id)).count==markers.count &&
        zip(markers,markers.dropFirst()).allSatisfy{$0.phase<$1.phase}
    }
}
struct V15AnimationTransition:Codable,Equatable{
    let from,to:String
    let blendSeconds:Double
    var valid:Bool{
        from != to && V15AnimationSpec.token(from) && V15AnimationSpec.token(to) &&
        blendSeconds.isFinite && (0.08...1).contains(blendSeconds)
    }
}
struct V15AnimationGraph:Equatable{
    let initial:String
    let clips:[V15AnimationSpec]
    let transitions:[V15AnimationTransition]
    private let index:[String:V15AnimationSpec]
    init(initial:String,clips:[V15AnimationSpec],transitions:[V15AnimationTransition])throws{
        guard (1...32).contains(clips.count),clips.allSatisfy(\.valid),
              Set(clips.map(\.id)).count==clips.count,
              transitions.count<=992,transitions.allSatisfy(\.valid),
              Set(transitions.map{$0.from+":"+$0.to}).count==transitions.count
        else{throw V15AnimationFault.invalidGraph}
        let index=Dictionary(uniqueKeysWithValues:clips.map{($0.id,$0)})
        guard index[initial] != nil,transitions.allSatisfy({index[$0.from] != nil && index[$0.to] != nil})
        else{throw V15AnimationFault.invalidGraph}
        self.initial=initial
        self.clips=clips
        self.transitions=transitions
        self.index=index
    }
    func spec(_ id:String)->V15AnimationSpec?{index[id]}
    func transition(from:String,to:String)->V15AnimationTransition?{
        transitions.first{$0.from==from && $0.to==to}
    }
}
struct V15AnimationPoseCursor:Equatable{
    let clip:String
    let phase:Double
}
struct V15AnimationBlendSample:Equatable{
    let from,to:V15AnimationPoseCursor
    let blend:Double
    var valid:Bool{
        [from.phase,to.phase,blend].allSatisfy{$0.isFinite && (0...1).contains($0)}
    }
}
struct V15AnimationEvent:Equatable,Hashable{
    let serial,cycle:UInt64
    let clip,marker:String
}
struct V15AnimationStep:Equatable{
    let sample:V15AnimationBlendSample
    let events:[V15AnimationEvent]
}
struct V15AnimationInput:Equatable{
    let requested:String
    let elapsed,travel:Double
    let paused:Bool
    var valid:Bool{
        elapsed.isFinite && (0...0.1).contains(elapsed) &&
        travel.isFinite && (0...0.5).contains(travel)
    }
}

/// An interrupted blend is completed before a new source is selected.
/// The existing two-palette shader can therefore remain exact at the handoff
/// without inventing a third palette or jumping to an approximate pose.
struct V15AnimationController {
    let graph:V15AnimationGraph
    private(set) var current:String
    private(set) var phase:Double
    private var from:V15AnimationPoseCursor
    private(set) var serial:UInt64=1
    private(set) var cycle:UInt64=0
    private var transitionElapsed:Double=0
    private var transitionDuration:Double=0
    private(set) var queued:String?
    private(set) var completed=false
    init(graph:V15AnimationGraph,initialPhase:Double=0)throws{
        guard initialPhase.isFinite,(0...1).contains(initialPhase) else{throw V15AnimationFault.invalidInput}
        self.graph=graph
        current=graph.initial
        phase=initialPhase
        from = .init(clip:graph.initial,phase:initialPhase)
    }
    var isBlending:Bool{transitionDuration>0 && transitionElapsed<transitionDuration}
    var sample:V15AnimationBlendSample{
        let x=transitionDuration>0 ? min(1,transitionElapsed/transitionDuration):1
        let w=x*x*(3-2*x)
        return .init(from:from,to:.init(clip:current,phase:phase),blend:w)
    }
    private mutating func start(_ target:String)throws{
        guard let edge=graph.transition(from:current,to:target) else{throw V15AnimationFault.unsupported}
        guard serial<UInt64.max else{throw V15AnimationFault.sequenceLimit}
        from = .init(clip:current,phase:phase)
        current=target
        phase=0
        serial+=1
        cycle=0
        completed=false
        queued=nil
        transitionElapsed=0
        transitionDuration=edge.blendSeconds
    }
    /// This function never accepts player position. Travel is a bounded,
    /// independently measured distance increment, not presentation root motion.
    mutating func step(_ input:V15AnimationInput)throws->V15AnimationStep{
        guard input.valid else{throw V15AnimationFault.invalidInput}
        guard graph.spec(input.requested) != nil else{throw V15AnimationFault.unsupported}
        if input.paused{return .init(sample:sample,events:[])}
        var next=self
        let result=try next.advance(input)
        self=next
        return result
    }
    private mutating func advance(_ input:V15AnimationInput)throws->V15AnimationStep{
        if input.requested==current{
            queued=nil
        }else{
            guard graph.transition(from:current,to:input.requested) != nil else{throw V15AnimationFault.unsupported}
            if isBlending{queued=input.requested}
            else{try start(input.requested)}
        }
        guard let clip=graph.spec(current) else{throw V15AnimationFault.invalidClip}
        let delta=(clip.clock == .elapsed ? input.elapsed:input.travel)/clip.duration
        var events=[V15AnimationEvent]()
        if !completed && delta>0{
            let raw=phase+delta
            if clip.loop == .once{
                let end=min(1,raw)
                events=markers(clip:clip,from:phase,to:end,cycle:cycle)
                phase=end
                completed=phase>=1
            }else{
                // At most five cycles at the validated input/duration bounds.
                // Every event has a stable transition serial and loop index.
                var remaining=raw
                events+=markers(clip:clip,from:phase,to:min(1,remaining),cycle:cycle)
                while remaining>=1{
                    guard cycle<UInt64.max else{throw V15AnimationFault.sequenceLimit}
                    cycle+=1
                    remaining-=1
                    events+=markers(clip:clip,from:0,to:min(1,remaining),cycle:cycle)
                }
                phase=remaining
            }
        }
        if isBlending{transitionElapsed=min(transitionDuration,transitionElapsed+input.elapsed)}
        // Do not consume time twice when a deferred request begins. It
        // starts at the next tick from the finished two-palette pose.
        if !isBlending,let queued,queued != current{
            // Keep this tick's fully blended sample and its events visible.
            // The next input may revoke the queued request before it starts.
            self.queued=queued
        }
        return .init(sample:sample,events:events)
    }
    private func markers(clip:V15AnimationSpec,from:Double,to:Double,cycle:UInt64)->[V15AnimationEvent]{
        clip.markers.filter{$0.phase>from && $0.phase<=to}.map{
            .init(serial:serial,cycle:cycle,clip:clip.id,marker:$0.id)
        }
    }
}

/// UI/scene owners may use this gate for authored events. It does not
/// convert unqualified frames into actions. An epoch change is explicit.
struct V15AnimationEventGate{
    private var scope:UInt64=0
    private var frame:UInt64=0
    private var seen=Set<V15AnimationEvent>()
    private var serial:UInt64=0
    private var cycle:UInt64=0
    private var clip:String?
    mutating func open(_ next:UInt64)->Bool{
        guard next>scope else{return false}
        scope=next
        frame=0
        serial=0
        cycle=0
        seen=[]
        clip=nil
        return true
    }
    mutating func accept(_ events:[V15AnimationEvent],scope expected:UInt64,frame next:UInt64,eligible:Bool)->[V15AnimationEvent]{
        guard expected==scope,scope>0,next>frame,events.count<=96 else{return []}
        frame=next
        var output=[V15AnimationEvent]()
        for event in events{
            guard event.serial>0,V15AnimationSpec.token(event.clip),V15AnimationSpec.token(event.marker),
                  event.serial>serial || (event.serial==serial && event.cycle>=cycle)
            else{continue}
            if event.serial != serial || event.cycle != cycle{
                if event.serial==serial,clip != event.clip{continue}
                serial=event.serial;cycle=event.cycle;clip=event.clip;seen=[]
            }
            guard clip==event.clip,seen.count<16,seen.insert(event).inserted else{continue}
            // Consume blocked events too: reissuing one in a later qualified
            // frame must not replay an interaction from a hidden scene.
            if eligible{output.append(event)}
        }
        return output
    }
}
