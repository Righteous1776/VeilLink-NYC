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
    private var clock:Double=0
    private var stationary:Double=0
    private var previousPhase:Double=0
    private var phase:Double=0
    private var initialized=false
    private var lastDistance:Double=0
    private var cycleDistance:Double=0
    private var idleSequence=0
    private var nextGestureAt:Double=3
    private var gestureStart:Double=0
    mutating func sample(record:V15WalkerRecord,id:UInt32,speed:Double,distance:Double,dt:Double)->(SIMD4<Float>,SIMD4<Float>){
        let delta=dt.isFinite ? max(0,min(0.1,dt)):0
        let speed=speed.isFinite ? max(0,min(10,speed)):0
        if !initialized{
            initialized=true
            lastDistance=distance.isFinite ? distance:0
            cycleDistance=Double(id%100)/100
            clock=Double(id%127)/127
            nextGestureAt=3+Double(id%7)
        }
        clock+=delta
        if distance.isFinite{
            cycleDistance+=max(0,min(0.5,distance-lastDistance))
            lastDistance=distance
        }
        let moving=speed>(current == .walk ? 0.20:0.38)
        var target:V15WalkerClip = moving ? .walk:.idle
        if moving{
            stationary=0;nextGestureAt=3+Double(id%7)
        }else{
            stationary+=delta
            if current == .look || current == .wave{
                if let clip=record.clip(current),clock-gestureStart<clip.duration{target=current}
                else{nextGestureAt=stationary+6+Double(id%5)}
            }else if stationary>=nextGestureAt{
                idleSequence=(idleSequence+1)%4
                target=idleSequence==3 ? .wave:.look
                gestureStart=clock
            }
        }
        if target != current{
            previous=current;previousPhase=phase
            current=target;blend=0
        }
        if let clip=record.clip(current){
            switch current{
            case .walk:phase=(cycleDistance/1.55).truncatingRemainder(dividingBy:1)
            case .idle:phase=(clock/clip.duration).truncatingRemainder(dividingBy:1)
            case .look,.wave:phase=max(0,min(1,(clock-gestureStart)/clip.duration))
            }
        }
        blend=min(1,blend+delta/0.24)
        let from=record.clip(previous)?.sample(phase:previousPhase) ?? .zero
        let to=record.clip(current)?.sample(phase:phase) ?? .zero
        let w=Float(blend*blend*(3-2*blend))
        return (.init(from.x,from.y,from.z,w),.init(to.x,to.y,to.z,0))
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
