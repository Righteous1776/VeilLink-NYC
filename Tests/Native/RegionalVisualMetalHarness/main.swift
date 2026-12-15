import Foundation
import Metal
import CryptoKit

/// An offscreen visual diagnostic. It draws every original triangle in
/// each selected layer; orthographic diagnostic colours do not represent
/// the game's HDR materials. Nothing is installed in the live world.
enum LabError:Error{case arguments,device,allocation,budget,frame,coverage}
func require(_ b:@autoclosure ()->Bool,_ s:String){
    let passed=b()
    if !passed{FileHandle.standardError.write(Data(("METAL_ASSERTION_FAIL "+s+"\n").utf8))}
    precondition(passed,s)
}
func sha(_ d:Data,_ s:String)->Bool{
    SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()==s
}
typealias S=V15RegionalVisualStage
let args=CommandLine.arguments
guard args.count==7 || args.count==3 else{throw LabError.arguments}
guard let sector=V15RegionalRoadPack.Sector(rawValue:args.last!) else{throw LabError.arguments}
func folder(_ i:Int)->URL{URL(fileURLWithPath:args[i],isDirectory:true)}
let terrain:V15RegionalTerrainPack
let roads:V15RegionalFacePack
let foundation:V15RegionalFoundationVisual
let stagedCatalog:V15RegionalCandidateCatalog?
if args.count==3{
    let catalog=try V15RegionalCandidateCatalog(root:folder(1))
    guard let reader=catalog.roads[sector] else{throw LabError.coverage}
    stagedCatalog=catalog
    terrain=catalog.terrain;roads=reader;foundation=catalog.foundations
}else{
    stagedCatalog=nil
    terrain=try V15RegionalTerrainPack(root:folder(1),expectedRevision:V15RegionalRoadPack.terrainPin,
        expectedVerification:V15RegionalRoadPack.terrainVerification)
    let original=try V15RegionalRoadPack(root:folder(2),sector:sector,originalIndex:URL(fileURLWithPath:args[5]),terrain:terrain)
    roads=try V15RegionalFacePack(retained:folder(3),source:original)
    foundation=try V15RegionalFoundationVisual(root:folder(4),terrain:terrain)
}
let staged=try S.sample(terrain:terrain,road:roads,foundation:foundation,budget:96*1024*1024)

 // Exercise a real two-cell boundary candidate before the original GPU test.
 // Select only from verified sector receipts, never invent missing cells.
 let batchBudget=96*1024*1024
 let available=Set(roads.keys)
 let sectorReaders=[sector:roads]
 var pair:[S.Key]?
 for key in roads.keys {
     guard let first=try? S.preflight(key:key,terrain:terrain,road:roads,foundation:foundation) else{continue}
     for neighbor in [S.Key(x:key.x+1,z:key.z),S.Key(x:key.x,z:key.z+1)] {
         guard available.contains(neighbor),
               let second=try? S.preflight(key:neighbor,terrain:terrain,road:roads,foundation:foundation),
               let firstMinimum=try? first.minimumPlan(),
               (try? S.BatchPlan(inputs:[first,second],primaryKeys:[],
                                 existingRetainedBytes:firstMinimum.totalReservation,budget:batchBudget)) != nil
         else{continue}
         pair=[key,neighbor]
         break
     }
     if pair != nil{break}
 }
 guard let pair else{throw LabError.coverage}
 let previous=try S.prepareBatch(keys:[pair[0]],primaryKeys:[],terrain:terrain,
     roads:sectorReaders,foundation:foundation,previous:nil,budget:batchBudget)
 let next=try S.prepareBatch(keys:pair,primaryKeys:[],terrain:terrain,
     roads:sectorReaders,foundation:foundation,previous:previous,budget:batchBudget)
 require(next.keys==pair && previous.keys==[pair[0]],"previous candidate preserved")
 require(next.plan.existingRetainedBytes==previous.retainedBytes,"previous retained charged")
 require(next.retainedBytes==next.cells.reduce(0){$0+$1.retainedBytes},"retained census")
 require(next.plan.totalReservation<=batchBudget,"batch budget")
 require(next.cells[0].terrain.vertices==previous.cells[0].terrain.vertices &&
         next.cells[0].terrain.indices==previous.cells[0].terrain.indices,"repeated terrain unchanged")
 require(next.cells[0].foundation.expand()==previous.cells[0].foundation.expand(),"repeated foundation unchanged")
 func rejectBatch(_ label:String,_ keys:[S.Key],_ primary:Set<S.Key>,_ budget:Int)throws{
     do{
         _=try S.prepareBatch(keys:keys,primaryKeys:primary,terrain:terrain,
             roads:sectorReaders,foundation:foundation,previous:previous,budget:budget)
     }catch{
         require(previous.keys==[pair[0]],"rejected candidate preserved previous")
         return
     }
     fatalError("accepted invalid batch: \(label)")
 }
 try rejectBatch("duplicate",[pair[0],pair[0]],[],batchBudget)
 try rejectBatch("primary overlap",pair,[pair[1]],batchBudget)
 try rejectBatch("no remaining budget",pair,[],max(1,previous.retainedBytes))
 print("REGIONAL_VISUAL_REAL_BATCH PASS keys=\(next.keys) triangles=\(next.triangleCount) retainedBytes=\(next.retainedBytes) priorBytes=\(previous.retainedBytes) reservedBytes=\(next.plan.totalReservation)")

guard let device=MTLCreateSystemDefaultDevice(),let queue=device.makeCommandQueue() else{throw LabError.device}
let shader="""
#include <metal_stdlib>
using namespace metal;
struct Out { float4 position [[position]]; };
struct U { float low; float high; float offsetX; float offsetZ; float width; float depth; };
inline Out project(float3 p,constant U& u){
    Out o;
    o.position=float4(2.0*(p.x+u.offsetX)/u.width-1.0,1.0-2.0*(p.z+u.offsetZ)/u.depth,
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
// Explicit dependency injection: a type initializer cannot capture the
// top-level guard binding of an executable's Metal device.
final class UploadLedger{
    let device:MTLDevice
    let limit:Int
    private(set) var charged=0
    init(device:MTLDevice,limit:Int){self.device=device;self.limit=limit}
    func upload(_ data:Data)throws->MTLBuffer{
        guard !data.isEmpty,data.count<=limit-charged,
              let buffer=data.withUnsafeBytes({p -> MTLBuffer? in
            guard let address=p.baseAddress else{return nil}
            return device.makeBuffer(bytes:address,length:p.count,options:.storageModeShared)
        }),buffer.length==data.count else{throw LabError.allocation}
        guard buffer.allocatedSize<=limit-charged else{throw LabError.budget}
        charged+=buffer.allocatedSize
        return buffer
    }
}
let uploads=UploadLedger(device:device,limit:96*1024*1024)
struct RoadPage{let vertex,index:MTLBuffer;let count:Int}
struct GPUCell {
    let source:S.Result
    let terrainVertex,terrainIndex:MTLBuffer
    let roads:[RoadPage]
    let foundationVertex:MTLBuffer
    let foundationIndex:MTLBuffer?
    init(_ source:S.Result,uploads:UploadLedger)throws{
        self.source=source
        terrainVertex=try source.terrain.vertices.withUnsafeBufferPointer{try uploads.upload(Data(buffer:$0))}
        terrainIndex=try source.terrain.indices.withUnsafeBufferPointer{try uploads.upload(Data(buffer:$0))}
        roads=try source.road.map{p in
            try RoadPage(vertex:uploads.upload(p.vertices),index:uploads.upload(p.indices),count:p.triangles*3)
        }
        foundationVertex=try uploads.upload(source.foundation.vertices)
        foundationIndex=source.foundation.indices.isEmpty ? nil:try uploads.upload(source.foundation.indices)
    }
    var expected:[Int]{[source.terrain.triangleCount,source.roadReceipt.triangles,source.foundation.triangles]}
}
func heights(_ cells:[GPUCell])throws->SIMD2<Float>{
    var low=Float.infinity,high = -Float.infinity
    func take(_ y:Float){low=min(low,y);high=max(high,y)}
    func read(_ data:Data,stride:Int){
        data.withUnsafeBytes{p in
            for i in Swift.stride(from:4,to:data.count,by:stride){
                take(Float(bitPattern:UInt32(littleEndian:p.loadUnaligned(fromByteOffset:i,as:UInt32.self))))
            }
        }
    }
    for cell in cells{
        for v in cell.source.terrain.vertices{take(v.y)}
        for p in cell.source.road{read(p.vertices,stride:20)}
        read(cell.source.foundation.vertices,stride:16)
    }
    guard low.isFinite,high.isFinite,high>=low else{throw LabError.coverage}
    return .init(low-1,high+1)
}
struct Frame{
    let rgb:[Int]
    let submitted:[Int]
    let perCell:[S.Key:Int]
    let pixelSHA256:String
}
func render(_ layers:Set<Int>,cells:[GPUCell],layout:S.FrameLayout)throws->Frame{
    guard Set(cells.map{$0.source.key})==Set(layout.placements.map{$0.key}),
          cells.count==layout.placements.count else{throw LabError.coverage}
    let range=try heights(cells)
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
        for cell in cells{
            guard let p=layout.placement(cell.source.key) else{throw LabError.coverage}
            let uniform:[Float]=[range.x,range.y,Float(p.offsetX),Float(p.offsetZ),
                                 Float(layout.widthMeters),Float(layout.depthMeters)]
            uniform.withUnsafeBufferPointer{u in
                e.setVertexBytes(u.baseAddress!,length:u.count*MemoryLayout<Float>.stride,index:1)
            }
            switch layer{
            case 0:
                e.setVertexBuffer(cell.terrainVertex,offset:0,index:0)
                e.drawIndexedPrimitives(type:.triangle,indexCount:cell.source.terrain.indices.count,
                    indexType:.uint32,indexBuffer:cell.terrainIndex,indexBufferOffset:0)
                submitted[0]+=cell.source.terrain.triangleCount
            case 1:
                for p in cell.roads{
                    e.setVertexBuffer(p.vertex,offset:0,index:0)
                    e.drawIndexedPrimitives(type:.triangle,indexCount:p.count,indexType:.uint16,indexBuffer:p.index,indexBufferOffset:0)
                    submitted[1]+=p.count/3
                }
            case 2:
                let flat=cell.source.foundation
                e.setVertexBuffer(cell.foundationVertex,offset:0,index:0)
                if let fi=cell.foundationIndex{
                    e.drawIndexedPrimitives(type:.triangle,indexCount:flat.triangles*3,
                        indexType:flat.mode == .index16 ? .uint16:.uint32,indexBuffer:fi,indexBufferOffset:0)
                }else{e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:flat.triangles*3)}
                submitted[2]+=flat.triangles
            default:break
            }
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
    var perCell=[S.Key:Int]()
    for p in layout.placements{
        // Use half-open raster partitions and a pixel-center test; the
        // edge pixels belong to exactly one viewport partition.
        let x0=Double(p.offsetX)*Double(size)/Double(layout.widthMeters)
        let x1=Double(p.offsetX+64)*Double(size)/Double(layout.widthMeters)
        let z0=Double(p.offsetZ)*Double(size)/Double(layout.depthMeters)
        let z1=Double(p.offsetZ+64)*Double(size)/Double(layout.depthMeters)
        var count=0
        for z in 0..<size where Double(z)+0.5>=z0 && Double(z)+0.5<z1{
            for x in 0..<size where Double(x)+0.5>=x0 && Double(x)+0.5<x1{
                let i=(z*size+x)*4
                if bytes[i]>200 || bytes[i+1]>200 || bytes[i+2]>200{count+=1}
            }
        }
        perCell[p.key]=count
    }
    let digest=SHA256.hash(data:Data(bytes)).map{String(format:"%02x",$0)}.joined()
    return .init(rgb:pixels,submitted:submitted,perCell:perCell,pixelSHA256:digest)
}
func verify(_ cells:[GPUCell],layout:S.FrameLayout,label:String)throws->[Int]{
    let expected=cells.reduce([0,0,0]){a,c in zip(a,c.expected).map{$0.0+$0.1}}
    for layer in 0..<3{
        let f=try render([layer],cells:cells,layout:layout)
        require(f.submitted[layer]==expected[layer] && f.rgb[layer]>0,"individual layer readback")
        print("V15_METAL_FRAME label=\(label) layer=\(layer) sha256=\(f.pixelSHA256) triangles=\(f.submitted.reduce(0,+))")
        if layer==0{
            require(f.perCell.count==cells.count && f.perCell.values.allSatisfy{$0>0},"terrain visible in every cell")
        }
    }
    let merged=try render([0,1,2],cells:cells,layout:layout)
    require(merged.submitted==expected,"all original triangles submitted")
    require(merged.perCell.count==cells.count && merged.perCell.values.allSatisfy{$0>0},"combined frame covers every cell")
    print("V15_METAL_FRAME label=\(label) layer=all sha256=\(merged.pixelSHA256) triangles=\(merged.submitted.reduce(0,+))")
    return merged.rgb
}
let single=try GPUCell(staged,uploads:uploads)
let singleLayout=try S.FrameLayout(keys:[staged.key],primaryKeys:[])
let singlePixels=try verify([single],layout:singleLayout,label:"single")
print("REGIONAL_VISUAL_METAL PASS sector=\(sector.rawValue) triangles=\(single.expected) pixels=\(singlePixels) retainedBytes=\(staged.retainedBytes) reservedBytes=\(staged.plan.totalReservation) allocatedGPUBytes=\(uploads.charged)")
let sharedLayout=try S.FrameLayout(keys:next.keys,primaryKeys:[])
for edge in sharedLayout.edges{
    guard let a=next.cells.first(where:{$0.key==edge.lower}),
          let b=next.cells.first(where:{$0.key==edge.upper}) else{throw LabError.coverage}
    let report=try S.compareSeam(edge,lower:a.terrain,upper:b.terrain)
    print("REGIONAL_VISUAL_SEAM samples=\(report.matchedSamples) gaps=\(report.unmatchedSamples) unequal=\(report.unequalHeights) maxDelta=\(report.maximumHeightDelta)")
    require(report.unequalHeights==0,"retained common seam sample heights agree")
}
let shared=try next.cells.map{try GPUCell($0,uploads:uploads)}
let sharedPixels=try verify(shared,layout:sharedLayout,label:"shared")
print("REGIONAL_VISUAL_SHARED_METAL PASS cells=\(shared.count) triangles=\(next.triangleCount) pixels=\(sharedPixels) allocatedGPUBytes=\(uploads.charged)")


// Select a deterministic true cross-sector edge using the real catalog.
// The same input and renderer must produce identical complete readback
// bytes regardless of the transport container. Not production HDR proof.
if let catalog=stagedCatalog{
    let ready=Set(catalog.coverage().statuses.filter{$0.availability == .ready}.map(\.key))
    var connected:V15RegionalCandidateCatalog.ConnectedBatch?
    for key in ready.sorted(by:{($0.x,$0.z)<($1.x,$1.z)}){
        for side in [V15TerrainBoundaryTopology.Side.east,.south]{
            let neighbor=side.neighbor(of:key)
            guard ready.contains(neighbor),
                  V15RegionalRoadPack.Sector.allCases.first(where:{$0.contains(key)}) !=
                    V15RegionalRoadPack.Sector.allCases.first(where:{$0.contains(neighbor)})
            else{continue}
            // Explicitly continue past source-held seams, never synthesize
            // geometry or claim an unverified edge.
            do{
                connected=try catalog.prepareConnected(keys:[key,neighbor],budget:batchBudget)
                break
            }catch V15RegionalCandidateCatalog.Invalid.seam{continue}
            catch V15RegionalCandidateCatalog.Invalid.budget{continue}
        }
        if connected != nil{break}
    }
    guard let connected else{throw LabError.coverage}
    require(connected.completeTerrainEdges && connected.keys.count==2,"exact cross-sector edge")
    let gpu=try connected.visual.cells.map{try GPUCell($0,uploads:uploads)}
    _=try verify(gpu,layout:connected.layout,label:"cross-sector")
    print("V15_METAL_CROSS_SECTOR PASS keys=\(connected.keys) triangles=\(connected.visual.triangleCount) nativeActivation=false")
}
