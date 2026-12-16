#if canImport(Metal)
import Foundation
import Metal
import CryptoKit

/// Actual offscreen renderer for the joint regional resource owner.
/// Uses the original compact vertex/index streams, not a second upload.
/// This is a diagnostic projection, not the production HDR/material pass.
/// Render target storage has its own explicit budget, separate from the
/// regional resource reservation and not represented as device RSS.
final class V15RegionalJointRenderer {
    typealias Owner=V15RegionalJointOwner
    typealias Key=Owner.Key
    enum Failure:Error,Equatable{
        case device,allocation,budget,coverage,encoding,stale,busy,gpu,notCompleted
    }
    enum Layer:Int,CaseIterable,Hashable {
        case terrain,road,foundation
    }
    struct Counts:Equatable {
        var terrain=0
        var road=0
        var foundation=0
        var total:Int{terrain+road+foundation}
        subscript(layer:Layer)->Int{
            get{
                switch layer{case .terrain:return terrain;case .road:return road;case .foundation:return foundation}
            }
            set{
                switch layer{case .terrain:terrain=newValue;case .road:road=newValue;case .foundation:foundation=newValue}
            }
        }
    }
    struct FrameEvidence:Equatable {
        let epoch,generation:UInt64
        let sourceIdentity:String
        let layers:Set<Layer>
        let submitted,pixels:Counts
        let perCell:[Key:Int]
        let pixelSHA256:String
        let targetBytes:UInt64
        let width,height:Int
        let gpuMilliseconds:Double?
        let defaultWorldActive=false
    }
    final class Submission {
        fileprivate let owner:Owner
        fileprivate let lease:Owner.FrameLease
        fileprivate let command:MTLCommandBuffer
        fileprivate let layout:V15RegionalVisualStage.FrameLayout
        fileprivate let layers:Set<Layer>
        fileprivate let submitted:Counts
        fileprivate var consumed=false
        fileprivate init(owner:Owner,lease:Owner.FrameLease,command:MTLCommandBuffer,
            layout:V15RegionalVisualStage.FrameLayout,layers:Set<Layer>,submitted:Counts){
            self.owner=owner;self.lease=lease;self.command=command
            self.layout=layout;self.layers=layers;self.submitted=submitted
        }
        var status:MTLCommandBufferStatus{command.status}
        var epoch:UInt64{lease.snapshot.epoch}
        var generation:UInt64{lease.snapshot.generation}
        /// Used only by the standalone host regression, never the
        /// real-time application render thread.
        #if V15_NATIVE_STAGE_HARNESS
        func waitForDiagnostic(){command.waitUntilCompleted()}
        #endif
    }
    private let device:MTLDevice
    private let queue:MTLCommandQueue
    private let pipelines:[MTLRenderPipelineState]
    private let depthState:MTLDepthStencilState
    private let color:MTLTexture
    private let depth:MTLTexture
    private let size:Int
    let targetBytes:UInt64
    private var active:Submission?

    init(device:MTLDevice,size:Int=512,targetBudget:UInt64=8*1024*1024)throws{
        guard [128,256,512,1024].contains(size),targetBudget>0,
              targetBudget<=32*1024*1024 else{throw Failure.budget}
        // Account for both 4-byte textures, row/alignment allowance and
        // one exact readback buffer before allocating either target.
        let pixels=UInt64(size*size)
        let readback=pixels*4
        let estimate=pixels*8+2*65536+readback
        guard estimate<=targetBudget else{throw Failure.budget}
        guard let queue=device.makeCommandQueue() else{throw Failure.device}
        let library=try device.makeLibrary(source:Self.shader,options:nil)
        func pipeline(_ vertex:String,_ fragment:String)throws->MTLRenderPipelineState{
            let d=MTLRenderPipelineDescriptor()
            guard let v=library.makeFunction(name:vertex),
                  let f=library.makeFunction(name:fragment) else{throw Failure.device}
            d.vertexFunction=v;d.fragmentFunction=f
            d.colorAttachments[0].pixelFormat = .rgba8Unorm
            d.depthAttachmentPixelFormat = .depth32Float
            return try device.makeRenderPipelineState(descriptor:d)
        }
        let pipelines=try [pipeline("terrainV","terrainF"),pipeline("roadV","roadF"),pipeline("flatV","foundationF")]
        let ds=MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual;ds.isDepthWriteEnabled=true
        guard let state=device.makeDepthStencilState(descriptor:ds) else{throw Failure.device}
        let cd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:size,height:size,mipmapped:false)
        cd.usage=[.renderTarget];cd.storageMode = .shared
        let dd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:size,height:size,mipmapped:false)
        dd.usage=[.renderTarget];dd.storageMode = .private
        guard let color=device.makeTexture(descriptor:cd),let depth=device.makeTexture(descriptor:dd)
        else{throw Failure.allocation}
        let actual=UInt64(color.allocatedSize)+UInt64(depth.allocatedSize)+readback
        guard actual<=targetBudget else{throw Failure.budget}
        self.device=device;self.queue=queue;self.pipelines=pipelines
        depthState=state;self.color=color;self.depth=depth
        self.size=size;targetBytes=actual
    }
    private static let shader="""
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; };
    struct U { float low; float high; float offsetX; float offsetZ; float width; float depth; };
    inline Out project(float3 p,constant U& u){
        Out o;
        o.position=float4(2.0*(p.x+u.offsetX)/u.width-1.0,
            1.0-2.0*(p.z+u.offsetZ)/u.depth,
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
    private static func heightRange(_ cells:[Owner.GPUCell])throws->SIMD2<Float>{
        var low=Float.infinity,high = -Float.infinity
        func read(_ b:Owner.Buffer,stride:Int)throws{
            guard b.object.storageMode == .shared,b.object.length==b.receipt.bytes,
                  b.object.length>=stride,b.object.length%stride==0 else{throw Failure.coverage}
            let raw=UnsafeRawBufferPointer(start:b.object.contents(),count:b.object.length)
            for offset in Swift.stride(from:4,to:raw.count,by:stride){
                let bits=UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset,as:UInt32.self))
                let y=Float(bitPattern:bits)
                guard y.isFinite else{throw Failure.coverage}
                low=min(low,y);high=max(high,y)
            }
        }
        for cell in cells{
            try read(cell.terrainVertices,stride:MemoryLayout<SIMD3<Float>>.stride)
            for page in cell.road{try read(page.vertices,stride:20)}
            try read(cell.foundationVertices,stride:16)
        }
        guard low.isFinite,high.isFinite,high>=low,high-low<20000 else{throw Failure.coverage}
        return .init(low-1,high+1)
    }
    private static func validIndex(_ b:Owner.Buffer,count:Int,stride:Int)->Bool{
        count>0 && b.object.length==count*stride
    }
    /// Only the serial owner calls submit and finish. There is no wait
    /// in submit; an active command owns its source lease until actual
    /// GPU completion. A second render cannot overwrite the target.
    func submit(owner:Owner,layers:Set<Layer>=Set(Layer.allCases))throws->Submission{
        guard active==nil else{throw Failure.busy}
        guard !layers.isEmpty,let lease=owner.acquireFrame() else{throw Failure.stale}
        var submittedCommand=false
        defer{if !submittedCommand{owner.abandonFrame(lease)}}
        let layout=try V15RegionalVisualStage.FrameLayout(
            keys:lease.snapshot.cells.map(\.key),primaryKeys:[])
        guard let command=queue.makeCommandBuffer() else{throw Failure.encoding}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor=MTLClearColor(red:0,green:0,blue:0,alpha:1)
        pass.depthAttachment.texture=depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth=1
        guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else{throw Failure.encoding}
        var counts=Counts(),failure:Error?
        let borrowed=owner.withFrameCells(lease){cells in
            do{
                guard Set(cells.map(\.key))==lease.snapshot.keys,cells.count==layout.placements.count else{
                    throw Failure.coverage
                }
                let range=try Self.heightRange(cells)
                encoder.setDepthStencilState(depthState)
                encoder.setCullMode(.none)
                for layer in layers.sorted(by:{$0.rawValue<$1.rawValue}){
                    encoder.setRenderPipelineState(pipelines[layer.rawValue])
                    for cell in cells{
                        guard let placement=layout.placement(cell.key) else{throw Failure.coverage}
                        let uniform:[Float]=[range.x,range.y,Float(placement.offsetX),Float(placement.offsetZ),
                            Float(layout.widthMeters),Float(layout.depthMeters)]
                        uniform.withUnsafeBufferPointer{u in
                            encoder.setVertexBytes(u.baseAddress!,length:u.count*MemoryLayout<Float>.stride,index:1)
                        }
                        switch layer{
                        case .terrain:
                            let count=cell.terrainTriangles*3
                            guard Self.validIndex(cell.terrainIndices,count:count,stride:4) else{throw Failure.coverage}
                            encoder.setVertexBuffer(cell.terrainVertices.object,offset:0,index:0)
                            encoder.drawIndexedPrimitives(type:.triangle,indexCount:count,indexType:.uint32,
                                indexBuffer:cell.terrainIndices.object,indexBufferOffset:0)
                            counts[layer]+=cell.terrainTriangles
                        case .road:
                            for p in cell.road{
                                let count=p.triangles*3
                                guard Self.validIndex(p.indices,count:count,stride:2),
                                      p.faces.object.length==p.triangles*8,
                                      p.materials.object.length==p.triangles*2 else{throw Failure.coverage}
                                encoder.setVertexBuffer(p.vertices.object,offset:0,index:0)
                                encoder.drawIndexedPrimitives(type:.triangle,indexCount:count,indexType:.uint16,
                                    indexBuffer:p.indices.object,indexBufferOffset:0)
                                counts[layer]+=p.triangles
                            }
                        case .foundation:
                            let count=cell.foundationTriangles*3
                            encoder.setVertexBuffer(cell.foundationVertices.object,offset:0,index:0)
                            if let index=cell.foundationIndices{
                                let stride=cell.foundationMode == .index16 ? 2:4
                                guard cell.foundationMode != .raw,
                                      Self.validIndex(index,count:count,stride:stride) else{throw Failure.coverage}
                                encoder.drawIndexedPrimitives(type:.triangle,indexCount:count,
                                    indexType:stride==2 ? .uint16:.uint32,indexBuffer:index.object,indexBufferOffset:0)
                            }else{
                                guard cell.foundationMode == .raw,cell.foundationVertices.object.length==count*16
                                else{throw Failure.coverage}
                                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:count)
                            }
                            counts[layer]+=cell.foundationTriangles
                        }
                    }
                }
            }catch{failure=error}
        }
        encoder.endEncoding()
        guard borrowed else{throw Failure.stale}
        if let failure{throw failure}
        guard counts.total>0,counts.total<=lease.snapshot.triangles,
              layers.count<3 || counts.total==lease.snapshot.triangles else{throw Failure.coverage}
        let result=Submission(owner:owner,lease:lease,command:command,layout:layout,layers:layers,submitted:counts)
        guard owner.submitFrame(lease,command:command) else{throw Failure.stale}
        submittedCommand=true;active=result
        return result
    }
    /// Nonblocking until Metal reports terminal completion. Failure still
    /// retires the actual command lease; stale/duplicate results cannot
    /// release another generation's resources.
    func finish(_ value:Submission)throws->FrameEvidence{
        guard active===value,!value.consumed else{throw Failure.stale}
        guard value.command.status == .completed || value.command.status == .error
        else{throw Failure.notCompleted}
        guard value.owner.completeFrame(value.lease) else{throw Failure.stale}
        value.consumed=true;active=nil
        guard value.command.status == .completed else{throw Failure.gpu}
        var bytes=Data(count:size*size*4)
        bytes.withUnsafeMutableBytes{p in
            color.getBytes(p.baseAddress!,bytesPerRow:size*4,from:MTLRegionMake2D(0,0,size,size),mipmapLevel:0)
        }
        var pixels=Counts()
        var perCell=[Key:Int]()
        for p in value.layout.placements{perCell[p.key]=0}
        let layout=value.layout
        // Half-open pixel partitions preserve exact ownership at seams.
        bytes.withUnsafeBytes{p in
            let raw=p.bindMemory(to:UInt8.self)
            for y in 0..<size{
                for x in 0..<size{
                    let at=(y*size+x)*4
                    if raw[at]>200{pixels.terrain+=1}
                    if raw[at+1]>200{pixels.road+=1}
                    if raw[at+2]>200{pixels.foundation+=1}
                    if raw[at]>200 || raw[at+1]>200 || raw[at+2]>200{
                        let localX=(Double(x)+0.5)*Double(layout.widthMeters)/Double(size)
                        let localZ=(Double(y)+0.5)*Double(layout.depthMeters)/Double(size)
                        let key=Key(x:layout.minimumX+Int(localX/64),z:layout.minimumZ+Int(localZ/64))
                        if perCell[key] != nil{perCell[key,default:0]+=1}
                    }
                }
            }
        }
        let start=value.command.gpuStartTime,end=value.command.gpuEndTime
        let milliseconds:Double?=start.isFinite && end.isFinite && start>0 && end>=start ? (end-start)*1000:nil
        return .init(epoch:value.epoch,generation:value.generation,
            sourceIdentity:value.lease.snapshot.sourceIdentity,layers:value.layers,
            submitted:value.submitted,pixels:pixels,perCell:perCell,
            pixelSHA256:SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined(),
            targetBytes:targetBytes,width:size,height:size,gpuMilliseconds:milliseconds)
    }
}
#endif
