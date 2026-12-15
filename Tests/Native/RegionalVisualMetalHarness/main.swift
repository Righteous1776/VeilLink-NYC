import Foundation
import Metal
import CryptoKit

/// An offscreen visual diagnostic. It draws every original triangle in
/// each selected layer; orthographic diagnostic colours do not represent
/// the game's HDR materials. Nothing is installed in the live world.
enum LabError:Error{case arguments,device,allocation,budget,frame,coverage}
func require(_ b:@autoclosure ()->Bool,_ s:String){precondition(b(),s)}
func sha(_ d:Data,_ s:String)->Bool{
    SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==s
}
typealias S=V15RegionalVisualStage
let args=CommandLine.arguments
guard args.count==7,let sector=V15RegionalRoadPack.Sector(rawValue:args[6]) else{throw LabError.arguments}
func folder(_ i:Int)->URL{URL(fileURLWithPath:args[i],isDirectory:true)}
let terrain=try V15RegionalTerrainPack(root:folder(1),expectedRevision:V15RegionalRoadPack.terrainPin,
    expectedVerification:V15RegionalRoadPack.terrainVerification)
let original=try V15RegionalRoadPack(root:folder(2),sector:sector,originalIndex:URL(fileURLWithPath:args[5]),terrain:terrain)
let roads=try V15RegionalFacePack(retained:folder(3),source:original)
let foundation=try V15RegionalFoundationVisual(root:folder(4),terrain:terrain)
let staged=try S.sample(terrain:terrain,road:roads,foundation:foundation,budget:96*1024*1024)
guard let device=MTLCreateSystemDefaultDevice(),let queue=device.makeCommandQueue() else{throw LabError.device}
let shader="""
#include <metal_stdlib>
using namespace metal;
struct Out { float4 position [[position]]; };
struct U { float low; float high; };
inline Out project(float3 p,constant U& u){
    Out o;
    o.position=float4(p.x/32.0-1.0,1.0-p.z/32.0,
        clamp((u.high-p.y)/(u.high-u.low),0.0,1.0),1.0);
    return o;
}
vertex Out terrainV(device const float3* p [[buffer(0)]],constant U& u [[buffer(1)]],uint id [[vertex_id]]){
    return project(p[id],u);
}
vertex Out roadV(device const float* p [[buffer(0)]],constant U& u [[buffer(1)]],uint id [[vertex_id]]){
    return project(float3(p[id*5],p[id*5+1],p[id*5+2]),u);
}
vertex Out flatV(device const float4* p [[buffer(0)]],constant U& u [[buffer(1)]],uint id [[vertex_id]]){
    return project(p[id].xyz,u);
}
fragment float4 terrainF(){return float4(1,0,0,1);}
fragment float4 roadF(){return float4(0,1,0,1);}
fragment float4 foundationF(){return float4(0,0,1,1);}
"""
let library=try device.makeLibrary(source:shader,options:nil)
func pipeline(_ vertex:String,_ fragment:String)throws->MTLRenderPipelineState{
    let d=MTLRenderPipelineDescriptor()
    guard let v=library.makeFunction(name:vertex),let f=library.makeFunction(name:fragment) else{throw LabError.device}
    d.vertexFunction=v;d.fragmentFunction=f
    d.colorAttachments[0].pixelFormat = .rgba8Unorm
    d.depthAttachmentPixelFormat = .depth32Float
    return try device.makeRenderPipelineState(descriptor:d)
}
let pipelines=try [pipeline("terrainV","terrainF"),pipeline("roadV","roadF"),pipeline("flatV","foundationF")]
let ds=MTLDepthStencilDescriptor();ds.depthCompareFunction = .lessEqual;ds.isDepthWriteEnabled=true
guard let depth=device.makeDepthStencilState(descriptor:ds) else{throw LabError.device}
let size=512
let c=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:size,height:size,mipmapped:false)
c.usage=[.renderTarget];c.storageMode = .shared
let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:size,height:size,mipmapped:false)
d.usage=[.renderTarget];d.storageMode = .private
guard let color=device.makeTexture(descriptor:c),let depthTexture=device.makeTexture(descriptor:d) else{throw LabError.allocation}
var charged=0
func upload(_ data:Data)throws->MTLBuffer{
    guard !data.isEmpty,let buffer=data.withUnsafeBytes({p -> MTLBuffer? in
        guard let address=p.baseAddress else{return nil}
        return device.makeBuffer(bytes:address,length:p.count,options:.storageModeShared)
    }),buffer.length==data.count else{throw LabError.allocation}
    charged+=buffer.allocatedSize
    guard charged<=96*1024*1024 else{throw LabError.budget}
    return buffer
}
let tv=try staged.terrain.vertices.withUnsafeBufferPointer{try upload(Data(buffer:$0))}
let ti=try staged.terrain.indices.withUnsafeBufferPointer{try upload(Data(buffer:$0))}
struct RoadPage{let vertex,index:MTLBuffer;let count:Int}
let pages=try staged.road.map{p in
    try RoadPage(vertex:upload(p.vertices),index:upload(p.indices),count:p.triangles*3)
}
let flat=staged.foundation
let fv=try upload(flat.vertices)
let fi=flat.indices.isEmpty ? nil:try upload(flat.indices)
var low=Float.infinity,high = -Float.infinity
func take(_ y:Float){low=min(low,y);high=max(high,y)}
for v in staged.terrain.vertices{take(v.y)}
func heights(_ data:Data,stride:Int){
    data.withUnsafeBytes{p in
        for i in Swift.stride(from:4,to:data.count,by:stride){
            take(Float(bitPattern:UInt32(littleEndian:p.loadUnaligned(fromByteOffset:i,as:UInt32.self))))
        }
    }
}
for p in staged.road{heights(p.vertices,stride:20)}
heights(flat.vertices,stride:16)
guard low.isFinite,high.isFinite,high>=low else{throw LabError.coverage}
var uniform=SIMD2<Float>(low-1,high+1)
struct Frame{
    let rgb:[Int]
    let submitted:[Int]
}
func render(_ layers:Set<Int>)throws->Frame{
    guard let command=queue.makeCommandBuffer() else{throw LabError.frame}
    let pass=MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture=color
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor=MTLClearColor(red:0,green:0,blue:0,alpha:1)
    pass.depthAttachment.texture=depthTexture
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.storeAction = .dontCare
    pass.depthAttachment.clearDepth=1
    guard let e=command.makeRenderCommandEncoder(descriptor:pass) else{throw LabError.frame}
    e.setDepthStencilState(depth);e.setCullMode(.none)
    var submitted=[0,0,0]
    for layer in layers.sorted(){
        e.setRenderPipelineState(pipelines[layer])
        e.setVertexBytes(&uniform,length:8,index:1)
        switch layer{
        case 0:
            e.setVertexBuffer(tv,offset:0,index:0)
            e.drawIndexedPrimitives(type:.triangle,indexCount:staged.terrain.indices.count,indexType:.uint32,indexBuffer:ti,indexBufferOffset:0)
            submitted[0]=staged.terrain.triangleCount
        case 1:
            for p in pages{
                e.setVertexBuffer(p.vertex,offset:0,index:0)
                e.drawIndexedPrimitives(type:.triangle,indexCount:p.count,indexType:.uint16,indexBuffer:p.index,indexBufferOffset:0)
                submitted[1]+=p.count/3
            }
        case 2:
            e.setVertexBuffer(fv,offset:0,index:0)
            if let fi{
                e.drawIndexedPrimitives(type:.triangle,indexCount:flat.triangles*3,
                    indexType:flat.mode == .index16 ? .uint16:.uint32,indexBuffer:fi,indexBufferOffset:0)
            }else{e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:flat.triangles*3)}
            submitted[2]=flat.triangles
        default:break
        }
    }
    e.endEncoding();command.commit();command.waitUntilCompleted()
    guard command.status == .completed else{throw LabError.frame}
    var bytes=[UInt8](repeating:0,count:size*size*4)
    bytes.withUnsafeMutableBytes{p in
        color.getBytes(p.baseAddress!,bytesPerRow:size*4,from:MTLRegionMake2D(0,0,size,size),mipmapLevel:0)
    }
    var pixels=[0,0,0]
    for i in stride(from:0,to:bytes.count,by:4){
        for channel in 0..<3 where bytes[i+channel]>200{pixels[channel]+=1}
    }
    return .init(rgb:pixels,submitted:submitted)
}
let expected=[staged.terrain.triangleCount,staged.roadReceipt.triangles,flat.triangles]
for layer in 0..<3{
    let f=try render([layer])
    require(f.submitted[layer]==expected[layer] && f.rgb[layer]>0,"individual layer readback")
}
let merged=try render([0,1,2])
require(merged.submitted==expected,"all original triangles submitted")
require(merged.rgb.reduce(0,+)>0,"combined nonempty frame")
print("REGIONAL_VISUAL_METAL PASS sector=\(sector.rawValue) triangles=\(expected) pixels=\(merged.rgb) retainedBytes=\(staged.retainedBytes) reservedBytes=\(staged.plan.totalReservation) allocatedGPUBytes=\(charged)")
