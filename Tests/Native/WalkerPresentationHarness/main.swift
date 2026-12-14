import Foundation

func check(_ condition:@autoclosure ()->Bool,_ message:String){
    precondition(condition(),message)
}
func reject(_ message:String,_ body:()throws->Void){
    do{try body();fatalError("accepted "+message)}
    catch{print("rejected",message)}
}
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let catalog=try JSONDecoder().decode(V15WalkerCatalogue.self,from:Data(contentsOf:root.appendingPathComponent("WALKER.json")))
check(catalog.valid,"original catalogue")
let records=Dictionary(uniqueKeysWithValues:catalog.records.map{($0.lod,$0)})
func input(_ id:UInt32,x:Double=0,z:Double=0,heading:Double=0,speed:Double=0,distance:Double=0,
           elevation:Double=0,ground:Double=0,transit:Bool=false)->V15WalkerPresentationInput{
    .init(id:id,x:x,z:z,heading:heading,speed:speed,distance:distance,elevation:elevation,
          groundOffset:ground,inTransit:transit)
}
func load(_ row:V15WalkerRecord)throws->V15WalkerSkinBank{
    try .init(record:row,
        mesh:Data(contentsOf:root.appendingPathComponent(row.mesh.path)),
        index:Data(contentsOf:root.appendingPathComponent(row.index.path)),
        palette:Data(contentsOf:root.appendingPathComponent(row.palette.path)))
}
let row=records[2]!
let bank=try load(row)
let idle=try V15WalkerSkinSample(record:row,from:.idle,fromPhase:0.2,to:.idle,toPhase:0.2,blend:1)
let walk=try V15WalkerSkinSample(record:row,from:.walk,fromPhase:0.6,to:.walk,toPhase:0.6,blend:1)
let blend=V15WalkerSkinSample(a:SIMD4(idle.b.x,idle.b.y,idle.b.z,0.5),b:walk.b)
let weight=try blend.terms(frames:row.frames).map(\.weight).reduce(0,+)
check(abs(weight-1)<0.00001,"partition of unity")
for i in bank.vertices.indices{
    let a=try bank.evaluated(vertex:i,sample:idle)
    let b=try bank.evaluated(vertex:i,sample:walk)
    let p=try bank.evaluated(vertex:i,sample:blend)
    let expected=a.position+(b.position-a.position)*0.5
    let expectedNormal=a.normal+(b.normal-a.normal)*0.5
    for k in 0..<3{
        check(abs(expected[k]-p.position[k])<0.00001,"linear position blend")
        check(abs(expectedNormal[k]-p.normal[k])<0.00001,"linear normal blend")
    }
}
reject("out-of-range phase"){_ = try V15WalkerSkinSample(record:row,from:.idle,fromPhase:1.1,to:.walk,toPhase:0,blend:1)}
reject("invalid frame"){_ = try bank.evaluated(vertex:0,sample:.init(a:SIMD4(-1,0,0,1),b:walk.b))}
reject("nonfinite blend"){_ = try bank.bounds(sample:.init(a:SIMD4(0,1,0,.nan),b:walk.b))}
reject("noninteger frame"){_ = try bank.bounds(sample:.init(a:SIMD4(0.5,1,0,1),b:walk.b))}
reject("out-of-range vertex"){_ = try bank.evaluated(vertex:bank.vertices.count,sample:idle)}
reject("nonadjacent frame pair"){_ = try bank.bounds(sample:.init(a:SIMD4(0,3,0,1),b:walk.b))}
let initial=try V15WalkerPresentationInstance.prepare(input:input(8,x:12,z:15,heading:Double.pi,ground:7),record:row,sample:idle)
check(initial.valid(record:row),"instance validated")
check(initial.shaderVectors.count==3 && initial.shaderVectors[2].w==initial.floor,"shader ABI")
let p=try initial.worldPosition(local:SIMD3(1,2,3),observerX:10,observerZ:11)
check(abs(p.x-3)<0.00001 && abs(p.z-7)<0.00001,"relative world anchor")
check(abs(p.y-(2+7.16-initial.floor))<0.00001,"authoritative terrain support")
let turned=try V15WalkerPresentationInstance.prepare(input:input(8,heading:Double.pi/2),record:row,sample:idle)
let turn=try turned.worldPosition(local:SIMD3(1,0,0),observerX:0,observerZ:0)
check(abs(turn.z+1)<0.00001 && abs(turn.x)<0.00001,"heading convention")
reject("passenger replacement"){_ = try V15WalkerPresentationInstance.prepare(input:input(3,transit:true),record:row,sample:idle)}
reject("elevated transfer"){_ = try V15WalkerPresentationInstance.prepare(input:input(3,elevation:0.5),record:row,sample:idle)}
reject("running without source clip"){_ = try V15WalkerPresentationInstance.prepare(input:input(3,speed:3),record:row,sample:idle)}
reject("nonfinite support"){_ = try V15WalkerPresentationInstance.prepare(input:input(3,ground:.nan),record:row,sample:idle)}
reject("nonfinite origin"){_ = try initial.worldPosition(local:SIMD3(.nan,0,0),observerX:0,observerZ:0)}
var owner=V15WalkerPresentationOwner()
let inputs=(1...20).map{input(UInt32($0),x:Double($0)*0.4,ground:Double($0)*0.1)}
let frame=owner.prepare(inputs:inputs,records:records,observerX:0,observerZ:0,dt:1.0/60)
check(frame.valid(records:records),"actual plan")
check(frame.count==8 && frame.triangles==54990,"original budget")
check(owner.residentActors==8,"bounded actor state")
let reversed=V15WalkerPresentationOwner()
var other=reversed
let otherFrame=other.prepare(inputs:Array(inputs.reversed()),records:records,observerX:0,observerZ:0,dt:1.0/60)
check(frame.ids==otherFrame.ids && frame.triangles==otherFrame.triangles,"stable unordered input")
let duplicate=owner.prepare(inputs:[input(1),input(1,x:4),input(2),input(3,transit:true)],records:records,observerX:0,observerZ:0,dt:1.0/60)
check(duplicate.ids==[2],"ambiguous identity retained by existing fallback")
let invalid=owner.prepare(inputs:inputs,records:records,observerX:.nan,observerZ:0,dt:1.0/60)
check(invalid.count==0 && owner.residentActors==0,"invalid camera resets presentation")
let low=owner.prepare(inputs:inputs,records:[2:row],observerX:0,observerZ:0,dt:0)
check(low.count==8 && low.triangles==14392,"qualified LOD2 fallback")
let none=owner.prepare(inputs:inputs,records:[0:records[0]!],observerX:0,observerZ:0,dt:0)
check(none.count==0,"mandatory low tier absent")
for i in 0..<1200{
    var actor=[V15WalkerPresentationInput]()
    for j in 1...32{
        let x=Double((j*7+i)%250)/10
        let speed:Double=i%4==0 ? 1.2:0
        let distance=Double(i)/60
        let ground=Double(j)*0.05
        actor.append(input(UInt32(j),x:x,speed:speed,distance:distance,ground:ground,transit:j%11==0))
    }
    let result=owner.prepare(inputs:actor,records:records,observerX:0,observerZ:0,dt:1.0/60)
    check(result.valid(records:records),"continuous actor batch")
    check(result.count<=8 && owner.residentActors<=8,"bounded actor states")
    check(!result.ids.contains(11) && !result.ids.contains(22),"transit never replaced")
}
owner.reset()
check(owner.residentActors==0,"retire presentation")
print("V15_WALKER_PRESENTATION PASS")

// Synthetic raw readbacks exercise exact half-float handling; actual
// simulator pixel and vertex data is separately checked by Apple Metal.
func rawPixels(width:Int=16,height:Int=16,stride:Int=128,night:Bool=false,shift:Int=0)->Data{
    var result=Data(count:height*stride)
    result.withUnsafeMutableBytes{(raw:UnsafeMutableRawBufferPointer) in
        for y in 2..<14{
            for x in (2+shift)..<(14+shift){
                let intensity=Float16(Double(x+y)/32*(night ? 0.25:1))
                let channels=[intensity,Float16(0.2)*(night ? 0.25:1),Float16(0.1),Float16(1)]
                for k in 0..<4{
                    raw.storeBytes(of:channels[k].bitPattern.littleEndian,toByteOffset:y*stride+x*8+k*2,as:UInt16.self)
                }
            }
        }
    }
    return result
}
let raw=rawPixels()
let rawNight=rawPixels(night:true)
let day=try V15WalkerPixelEvidence.decode(data:raw,width:16,height:16,rowBytes:128)
let night=try V15WalkerPixelEvidence.decode(data:rawNight,width:16,height:16,rowBytes:128)
check(day.coverage==144 && day.bounds.width==12 && day.bounds.height==12,"pixel geometry")
try day.validateDayNight(night)
check(day.meanLuminance>night.meanLuminance && day.maskFingerprint==night.maskFingerprint,"lighting only")
let preview=try V15WalkerPixelEvidence.preview(data:raw,width:16,height:16,rowBytes:128)
check(preview.count==16*16*4,"display preview size")
check(preview[3]==0 && preview[(2*16+2)*4+3]==255,"preview alpha")
let shifted=try V15WalkerPixelEvidence.decode(data:rawPixels(shift:1),width:16,height:16,rowBytes:128)
reject("shifted mask"){try day.validateDayNight(shifted)}
reject("same lighting"){try day.validateDayNight(day)}
reject("empty"){_ = try V15WalkerPixelEvidence.decode(data:Data(count:2048),width:16,height:16,rowBytes:128)}
reject("truncated"){_ = try V15WalkerPixelEvidence.decode(data:Data(raw.dropLast()),width:16,height:16,rowBytes:128)}
reject("invalid stride"){_ = try V15WalkerPixelEvidence.decode(data:raw,width:16,height:16,rowBytes:124)}
var corrupt=raw
corrupt[0]=0;corrupt[1]=0x7c
reject("infinite background"){_ = try V15WalkerPixelEvidence.decode(data:corrupt,width:16,height:16,rowBytes:128)}
var alpha=raw
alpha[(2*16+2)*8+6]=0
alpha[(2*16+2)*8+7]=0x38
reject("unexpected alpha"){_ = try V15WalkerPixelEvidence.decode(data:alpha,width:16,height:16,rowBytes:128)}
let padded=try V15WalkerPixelEvidence.decode(data:rawPixels(stride:256),width:16,height:16,rowBytes:256)
check(padded==day,"padded rows ignore unused bytes")

var probe=Data(count:bank.vertices.count*32)
try probe.withUnsafeMutableBytes{(bytes:UnsafeMutableRawBufferPointer) in
    for i in bank.vertices.indices{
        let ref=try bank.evaluated(vertex:i,sample:blend)
        let values=[ref.position.x,ref.position.y,ref.position.z,Float(1),
                    ref.normal.x,ref.normal.y,ref.normal.z,Float(0)]
        for k in 0..<8{
            bytes.storeBytes(of:values[k].bitPattern.littleEndian,toByteOffset:i*32+k*4,as:UInt32.self)
        }
    }
}
let verified=try V15WalkerProbeEvidence.compare(bank:bank,sample:blend,data:probe)
check(verified.count==bank.vertices.count && verified.maximumPositionError==0 && verified.maximumNormalError==0,"exact reference layout")
var changed=probe
changed.withUnsafeMutableBytes{(raw:UnsafeMutableRawBufferPointer) in
    raw.storeBytes(of:Float(100).bitPattern.littleEndian,toByteOffset:0,as:UInt32.self)
}
reject("incorrect GPU position"){_ = try V15WalkerProbeEvidence.compare(bank:bank,sample:blend,data:changed)}
reject("short probe"){_ = try V15WalkerProbeEvidence.compare(bank:bank,sample:blend,data:Data(probe.dropLast()))}
print("V15_WALKER_READBACK_VALIDATION PASS")
var evaluated=0
for lod in [0,1,2]{
    let source=try load(records[lod]!)
    let result=try V15WalkerSkinAudit.run(bank:source)
    check(result.samples==72 && result.maximumHeight<4,"full original motion sweep")
    evaluated+=result.vertexEvaluations
    print("V15_WALKER_SUPPORT_AUDIT",result.lod,result.samples,result.vertexEvaluations,
          result.minimumSupportError,result.maximumSupportError,result.maximumHeight)
}
print("V15_WALKER_SKIN_REFERENCE PASS",evaluated)

var supportBytes=0
for lod in [0,1,2]{
    let source=try load(records[lod]!)
    do{
        let support=try V15WalkerSupportEnvelope.build(bank:source)
        check(support.compatible(record:source.record),"exact mesh and palette identity")
        var samples=try V15WalkerSkinAudit.samples(record:source.record)
        for i in 0..<48{
            let first=V15WalkerClip.allCases[i%4]
            let second=V15WalkerClip.allCases[(i/4+1)%4]
            let a=Double((i*17)%101)/100
            let b=Double((i*31)%101)/100
            let weight=Float((i*19)%101)/100
            samples.append(try .init(record:source.record,from:first,fromPhase:a,to:second,toPhase:b,blend:weight))
        }
        let audit=try support.audit(bank:source,samples:samples)
        check(audit.maximumError<=0.0001,"convex support reference")
        supportBytes+=support.bytes
        print("V15_WALKER_SUPPORT_ENVELOPE PASS",lod,support.candidates.count,support.indexedVertexCount,
            support.bytes,audit.samples,audit.maximumError,audit.minimumLegacyError,audit.maximumLegacyError)
    }catch V15WalkerSupportFault.capacity{
        // Exact support is optional. Never silently prune a source vertex
        // that may provide the true minimum. Report this LOD as blocked.
        print("V15_WALKER_SUPPORT_ENVELOPE BLOCKED capacity",lod)
    }
}
print("V15_WALKER_SUPPORT_ENVELOPE_BYTES",supportBytes)
