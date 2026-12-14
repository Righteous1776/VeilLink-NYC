import Foundation

enum V15WalkerClip:String,Codable,CaseIterable{
    case idle,look="look_around",walk,wave
}
struct V15WalkerPayload:Decodable{
    let path,sha256:String
    let bytes:Int
    func valid(name:String,size:Int)->Bool{
        path==name && bytes==size && bytes>0 && bytes<=16*1024*1024 &&
        sha256.utf8.count==64 && sha256.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
}
struct V15WalkerClipRecord:Decodable{
    let name:V15WalkerClip
    let start,count:Int
    let duration:Double
    func sample(phase:Double)->SIMD3<Float>{
        let x=max(0,min(1,phase.isFinite ? phase:0))*Double(count-1)
        let i=min(count-1,Int(x))
        return .init(Float(start+i),Float(start+min(count-1,i+1)),Float(x-Double(i)))
    }
}
struct V15WalkerRecord:Decodable{
    let lod,jointCount,frames,vertices,indices:Int
    let sourceSHA256,baseTexture:String
    let baseColor,min,max:[Float]
    var normalTexture:String?=nil
    var surfaceTexture:String?=nil
    var roughness:Float?=nil
    var metallic:Float?=nil
    var normalScale:Float?=nil
    var floorSamples:[Float]?=nil
    let clips:[V15WalkerClipRecord]
    let mesh,index,palette:V15WalkerPayload
    var triangles:Int{indices/3}
    var valid:Bool{
        let pins=["60f7fec2c35fc46b848d99da4c67f43213eea6d8464aa05ac683ffacf2a576d7",
                  "ed578eebe688843f684391719158a08bf454665fd63f16df6b4745a57cffda9f",
                  "9ae23cac191eb57ca75750b9af94afb0c909ab257b6868843a4de6cf16004734"]
        guard (0...2).contains(lod),sourceSHA256==pins[lod],jointCount==55,frames==359,
              (1...200000).contains(vertices),indices==[27997,8999,1799][lod]*3,
              mesh.valid(name:"lod"+String(lod)+".meshbin",size:vertices*64),
              index.valid(name:"lod"+String(lod)+".indices",size:indices*4),
              palette.valid(name:"lod"+String(lod)+".palette",size:frames*jointCount*64),
              baseTexture.utf8.count==64,baseTexture.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),
              baseColor.count==4,baseColor.allSatisfy({$0.isFinite && (0...1).contains($0)}),
              min.count==3,max.count==3,(0..<3).allSatisfy({min[$0].isFinite && max[$0].isFinite && max[$0]>min[$0] && max[$0]-min[$0]<=4}),
              (1.7...1.9).contains(max[1]-min[1]),clips.count==4,Set(clips.map{$0.name})==Set(V15WalkerClip.allCases) else{return false}
        for value in [normalTexture,surfaceTexture].compactMap({$0}){
            guard value.utf8.count==64,value.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{return false}
        }
        guard (0...1).contains(roughness ?? 1),(0...1).contains(metallic ?? 0),
              (0...4).contains(normalScale ?? 1),floorSamples.map({$0.count==frames && $0.allSatisfy{$0.isFinite && abs($0)<=0.5}}) ?? true else{return false}
        var cursor=0
        for c in clips{
            guard c.start==cursor,c.count>=2,c.count<=frames-cursor,c.duration.isFinite,
                  c.duration>0,c.duration<=20 else{return false}
            cursor+=c.count
        }
        return cursor==frames
    }
    func floor(_ pair:(SIMD4<Float>,SIMD4<Float>))->Float{
        guard let floorSamples else{return min[1]}
        func at(_ p:SIMD4<Float>)->Float{
            let a=Int(p.x),b=Int(p.y)
            guard floorSamples.indices.contains(a),floorSamples.indices.contains(b) else{return min[1]}
            return floorSamples[a]+(floorSamples[b]-floorSamples[a])*p.z
        }
        let value=at(pair.0)+(at(pair.1)-at(pair.0))*pair.0.w
        return min[1]+Swift.max(-0.08,Swift.min(0.08,value-min[1]))
    }
    func clip(_ name:V15WalkerClip)->V15WalkerClipRecord?{clips.first{$0.name==name}}
}
struct V15WalkerCatalogue:Decodable{
    let schema:Int
    let records:[V15WalkerRecord]
    var valid:Bool{
        guard schema==1,records.count==3,Set(records.map{$0.lod})==[0,1,2],records.allSatisfy({$0.valid}),let first=records.first else{return false}
        return records.allSatisfy{row in
            zip(row.clips,first.clips).allSatisfy{a,b in a.name==b.name && a.start==b.start && a.count==b.count && abs(a.duration-b.duration)<0.0001}
        }
    }
}
struct V15WalkerMotion {
    private(set) var current:V15WalkerClip = .idle
    private(set) var previous:V15WalkerClip = .idle
    private(set) var blend:Double=1
    private var controller:V15AnimationController?
    private var stationary=0.0
    private var lastDistance:Double?
    private var idleSequence=0
    private var nextGestureAt:Double=3
    private var requestedGesture:V15WalkerClip?
    private var moving=false

    static func graph(record:V15WalkerRecord)throws->V15AnimationGraph{
        guard record.valid else{throw V15AnimationFault.invalidClip}
        let clips=record.clips.map{clip in
            V15AnimationSpec(id:clip.name.rawValue,
                duration:clip.name == .walk ? 1.55:clip.duration,
                clock:clip.name == .walk ? .travel:.elapsed,
                loop:clip.name == .walk || clip.name == .idle ? .cycle:.once,
                markers:[]) // Original asset provides no authored event markers.
        }
        let edges=clips.flatMap{from in
            clips.filter{$0.id != from.id}.map{to in
                V15AnimationTransition(from:from.id,to:to.id,blendSeconds:0.24)
            }
        }
        return try .init(initial:V15WalkerClip.idle.rawValue,clips:clips,transitions:edges)
    }

    private func pair(record:V15WalkerRecord,sample:V15AnimationBlendSample)->(SIMD4<Float>,SIMD4<Float>){
        let a=V15WalkerClip(rawValue:sample.from.clip).flatMap{record.clip($0)}?.sample(phase:sample.from.phase) ?? .zero
        let b=V15WalkerClip(rawValue:sample.to.clip).flatMap{record.clip($0)}?.sample(phase:sample.to.phase) ?? .zero
        return (.init(a.x,a.y,a.z,Float(sample.blend)),.init(b.x,b.y,b.z,0))
    }
    mutating func sample(record:V15WalkerRecord,id:UInt32,speed:Double,distance:Double,dt:Double)->(SIMD4<Float>,SIMD4<Float>){
        let delta=dt.isFinite ? max(0,min(0.1,dt)):0
        let speed=speed.isFinite ? max(0,min(10,speed)):0
        if controller==nil{
            if let graph=try? Self.graph(record:record){
                controller=try? V15AnimationController(graph:graph,initialPhase:Double(id%127)/127)
            }
            nextGestureAt=3+Double(id%7)
        }
        guard var state=controller else{
            let idle=record.clip(.idle)?.sample(phase:0) ?? .zero
            return (.init(idle.x,idle.y,idle.z,1),.init(idle.x,idle.y,idle.z,0))
        }
        // A teleport/reset or a nonfinite distance never manufactures gait
        // progress. The next measured continuous increment starts afresh.
        var travel=0.0
        if distance.isFinite,distance>=0{
            if let old=lastDistance,distance>=old,distance-old<=0.5{travel=distance-old}
            lastDistance=distance
        }else{lastDistance=nil}
        moving=speed>(moving ? 0.20:0.38)
        var target:V15WalkerClip = moving ? .walk:.idle
        if moving{
            stationary=0
            nextGestureAt=3+Double(id%7)
            requestedGesture=nil
        }else{
            stationary+=delta
            if let gesture=requestedGesture{
                if state.current==gesture.rawValue && state.completed{
                    requestedGesture=nil
                    nextGestureAt=stationary+6+Double(id%5)
                }else{target=gesture}
            }else if stationary>=nextGestureAt{
                idleSequence=(idleSequence+1)%4
                let gesture:V15WalkerClip=idleSequence==3 ? .wave:.look
                requestedGesture=gesture
                target=gesture
            }
        }
        let result=try? state.step(.init(requested:target.rawValue,elapsed:delta,travel:travel,paused:delta==0))
        controller=state
        let output=result?.sample ?? state.sample
        current=V15WalkerClip(rawValue:output.to.clip) ?? .idle
        previous=V15WalkerClip(rawValue:output.from.clip) ?? .idle
        blend=output.blend
        return pair(record:record,sample:output)
    }
}
struct V15WalkerSelection {
    static let maximum=8
    static let maximumDistance=22.0
    static func choose(_ input:[(id:UInt32,distance:Double)],previous:Set<UInt32>)->Set<UInt32>{
        var seen=Set<UInt32>()
        let values=input.filter{$0.distance.isFinite && $0.distance>=0 &&
            $0.distance<=(previous.contains($0.id) ? maximumDistance+3:maximumDistance) && seen.insert($0.id).inserted}
        let sorted=values.sorted{
            let a=$0.distance-(previous.contains($0.id) ? 2:0),b=$1.distance-(previous.contains($1.id) ? 2:0)
            return a==b ? $0.id<$1.id:a<b
        }
        return Set(sorted.prefix(maximum).map{$0.id})
    }
}
