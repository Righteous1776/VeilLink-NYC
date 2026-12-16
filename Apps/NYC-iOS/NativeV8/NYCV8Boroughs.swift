import Foundation
import Metal
import simd

/// Coarse cells retain original exterior buildings without loading the whole city.
/// CPU frustum rejection is conservative; original instance records never change.
struct V8ViewFrustum {
    let eye,forward,right,up:SIMD3<Float>
    let aspect,nearPlane:Float
    init(params:SIMD4<Float>,mode:SIMD4<Float>) {
        let driving=mode.x>0.5,dist=driving ? max(mode.x>1.5 ? 1.5:2.5,mode.z):110
        let s=sin(params.w),c=cos(params.w)
        let first=driving && mode.z<0
        let seat=V13SedanCamera.isSeat(mode) ? V13SedanCamera.offset(encoded:mode.x):SIMD2<Float>.zero
        let e=first ? SIMD3<Float>(seat.x,mode.y-mode.z,seat.y):SIMD3<Float>(s*dist,driving ? mode.y+(mode.x>1.5 ? max(1.8,dist*0.4):max(2.8,dist*0.5)):75,c*dist)
        var target=first ? e+SIMD3<Float>(-s*10,0,-c*10):(driving ? SIMD3<Float>(-s*(mode.x>1.5 ? 0.5:4),mode.y+1.2,-c*(mode.x>1.5 ? 0.5:4)):SIMD3<Float>(0,10,0))
        let horizontal=hypot(target.x-e.x,target.z-e.z)
        target.y=e.y+V14CameraPitch.elevation(horizontal:horizontal,vertical:target.y-e.y,packed:mode.w)
        let f=simd_normalize(target-e),r=simd_normalize(simd_cross(f,SIMD3<Float>(0,1,0)))
        eye=e+SIMD3(params.x,0,params.y);forward=f;right=r;up=simd_cross(r,f);aspect=max(0.1,params.z);nearPlane=V13SedanCamera.nearPlane(mode)
    }
    // Actual local vertex bounds; not an assumed 64 m cell footprint.
    // A generous margin protects float conversion and CPU/GPU basis parity.
    func excludesMesh(_ chunk:V8LineChunk)->Bool{
        guard let b=chunk.shadowBounds else{return false}
        let center=(b.lo+b.hi)*0.5+SIMD3<Float>(Float(chunk.id.x)*64,0,Float(chunk.id.z)*64)
        let radius=simd_length((b.hi-b.lo)*0.5)+1
        guard [center.x,center.y,center.z,radius,eye.x,eye.y,eye.z,forward.x,forward.y,forward.z,right.x,right.y,right.z,up.x,up.y,up.z,aspect,nearPlane].allSatisfy({$0.isFinite}),radius>0,aspect>0 else{return false}
        return !intersects(center:center,radius:radius)
    }
    func intersects(center:SIMD3<Float>,radius:Float)->Bool {
        let rel=center-eye,z=simd_dot(rel,forward),x=simd_dot(rel,right),y=simd_dot(rel,up)
        let h=aspect/1.7320508,v:Float=1/1.7320508
        return z+radius>=nearPlane && z-radius<=1600 &&
          abs(x)-z*h<=radius*sqrt(1+h*h) && abs(y)-z*v<=radius*sqrt(1+v*v)
    }
}
final class V8BoroughRenderer {
    private let store:V8LineStore
    private let pipeline:MTLRenderPipelineState
    private let cull:MTLComputePipelineState
    struct Draw {
        let source,indices,args:MTLBuffer
        let candidates:Int
        var bytes:Int {indices.length+args.length}
        var completedCount:Int {Int(args.contents().assumingMemoryBound(to:UInt32.self)[1])}
    }
    // HDR lease released after indirect count read on GPU completion.
    private var scratchIndices:[MTLBuffer?]=[nil,nil]
    private var scratchArgs:[MTLBuffer?]=[nil,nil]
    private var buffer:MTLBuffer?
    private var previous:V15BoroughSourceKey?
    private var sourceEpoch:UInt64?
    private var demandCache=V15CoarseDemandCache()
    private struct SourceReply{
        let key:V15BoroughSourceKey
        let epoch:UInt64
        let buffer:MTLBuffer?
        let count:Int
        let succeeded:Bool
        let sourceConflict:Bool
        let reservation:V15PrimaryAllocationLease
    }
    private let sourceQueue=DispatchQueue(label:"nyc.v15.borough-source",qos:.userInitiated)
    private let sourceMailbox=V15MassingMailbox<SourceReply>()
    private(set) var sourcePending=false
    private var sourceReady=false
    var trackedBuffers:[MTLBuffer]{(buffer.map{[$0]} ?? [])+scratchIndices.compactMap{$0}+scratchArgs.compactMap{$0}}
    func close(){sourceReady=false;sourceMailbox.close()}
    func suspendCandidate(){sourceReady=false;_ = sourceMailbox.take()}
    private var count=0
    private var bounds=[V8CellID:(revision:String,center:SIMD3<Float>,radius:Float)]()
    private(set) var error:String?
    private(set) var opened=false
    private(set) var openFailure:String?
    private(set) var cpuBytes=0
    private(set) var gpuBytes=0
    private(set) var pending=0
    init(device:MTLDevice,library:MTLLibrary,directory:URL,color:MTLPixelFormat,depth:MTLPixelFormat,reserve:((Int)->V8StreamPermit?)?=nil,startOpen:Bool=true)throws {
        guard let vs=library.makeFunction(name:"nycV8BoroughVertex"),let fs=library.makeFunction(name:"nycV8BoroughFragment") else {throw V8PackError.invalid("Borough shaders missing")}
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vs;desc.fragmentFunction=fs;desc.colorAttachments[0].pixelFormat=color;desc.depthAttachmentPixelFormat=depth
        pipeline=try device.makeRenderPipelineState(descriptor:desc)
        guard let kernel=library.makeFunction(name:"nycV8CullBoroughs") else {throw V8PackError.invalid("Borough compute kernel missing")}
        cull=try device.makeComputePipelineState(function:kernel)
        store=V8LineStore(directory:directory,budget:32*1024*1024,kind:.boroughs,reserve:reserve,startOpen:startOpen)
    }
    func startOpening(){store.startOpening()}
    // CI diagnostic using the production compute kernel and actual GPU.
    func verifyCompute(device:MTLDevice,queue:MTLCommandQueue,completion:@escaping(Bool)->Void) {
        let positions:[SIMD4<Float>]=[SIMD4(0,0,0,0),SIMD4(0,75,160,0),
                                       SIMD4(10000,0,0,0),SIMD4(10,0,0,0)]
        var records=[SIMD4<Float>]()
        for p in positions {
            records.append(contentsOf:[p,SIMD4<Float>(2,2,2,0),.zero,.zero])
        }
        let source=records.withUnsafeBufferPointer{ptr -> MTLBuffer? in
            guard let p=ptr.baseAddress else{return nil}
            return device.makeBuffer(bytes:p,length:ptr.count*16,options:.storageModeShared)
        }
        guard let source,let indices=device.makeBuffer(length:16,options:.storageModeShared),
              let args=device.makeBuffer(length:16,options:.storageModeShared),
              let command=queue.makeCommandBuffer(),let compute=command.makeComputeCommandEncoder() else {
            completion(false);return
        }
        let words=args.contents().assumingMemoryBound(to:UInt32.self)
        words[0]=30;words[1]=0;words[2]=0;words[3]=0
        var count:UInt32=4
        var u=SIMD4<Float>(0,0,1.777778,0),mode=SIMD4<Float>.zero
        compute.setComputePipelineState(cull)
        compute.setBuffer(source,offset:0,index:0)
        compute.setBuffer(indices,offset:0,index:1)
        compute.setBuffer(args,offset:0,index:2)
        compute.setBytes(&count,length:4,index:3)
        compute.setBytes(&u,length:16,index:4)
        compute.setBytes(&mode,length:16,index:5)
        compute.dispatchThreadgroups(MTLSize(width:1,height:1,depth:1),threadsPerThreadgroup:MTLSize(width:4,height:1,depth:1))
        compute.endEncoding()
        command.addCompletedHandler{cb in
            guard cb.status == .completed else{completion(false);return}
            let result=args.contents().assumingMemoryBound(to:UInt32.self)
            guard result[0]==30,result[1]==2,result[2]==0,result[3]==0 else{completion(false);return}
            let ids=indices.contents().assumingMemoryBound(to:UInt32.self)
            completion(Set([ids[0],ids[1]]) == Set<UInt32>([0,3]))
        }
        command.commit()
    }
    // Preparation is intentionally command-buffer independent. Call once
    // per draw attempt using the same immutable simulation position.
    // Only the caller that receives true may encode this prepared source.
    func prepareSource(device:MTLDevice,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,
                       reserveGPU:((Int)->(() -> Void)?)?=nil,epoch:UInt64?=nil,
                       readHints:V15StreamReadHints = .init(),publish:(()->Void)?=nil)->Bool{
        sourcePending=false
        sourceReady=false
        func allocate(_ bytes:Int,_ make:()->MTLBuffer?)->MTLBuffer?{
            let finish:(() -> Void)?
            if let reserveGPU{guard let admitted=reserveGPU(bytes) else{return nil};finish=admitted}else{finish=nil}
            defer{finish?()}
            return make()
        }
        let demands=demandCache.demands(x:Double(params.x),z:Double(params.y),pressure:pressure)
        let snapshot=store.reconcile(demands,trim:pressure>=2,readHints:readHints)
        cpuBytes=snapshot.bytes;pending=snapshot.pending;error=snapshot.error
        opened=snapshot.opened;openFailure=snapshot.openFailure
        let visible:[V8LineChunk]
        if epoch != nil{
            // The GPU already evaluates the actual camera for every
            // original instance. Retain the same decoded residency set
            // across yaw/pitch changes, avoiding CPU cell-frustum scans
            // and camera-driven source regeneration. No new cells admitted.
            visible=V15BoroughResidentSource.select(snapshot.chunks)
            bounds.removeAll(keepingCapacity:true)
        }else{
            let current=Set(snapshot.chunks.map(\.id))
            bounds=bounds.filter{current.contains($0.key)}
            let frustum=V8ViewFrustum(params:params,mode:mode)
            var legacyVisible=[V8LineChunk]()
            for chunk in snapshot.chunks where !chunk.vertices.isEmpty {
                if bounds[chunk.id]?.revision != chunk.revision {
                    var lo=SIMD3<Float>(repeating:.greatestFiniteMagnitude),hi = -lo
                    for i in stride(from:0,to:chunk.vertices.count,by:4) {
                        let a=chunk.vertices[i],b=chunk.vertices[i+1]
                        let center=SIMD3(a.x,a.y+b.y*0.5,a.z)
                        let extent=SIMD3<Float>(repeating:simd_length(SIMD3(b.x,b.y,b.z))*0.5)
                        lo=simd_min(lo,center-extent);hi=simd_max(hi,center+extent)
                    }
                    bounds[chunk.id]=(chunk.revision,(lo+hi)*0.5,simd_length(hi-lo)*0.5)
                }
                if let b=bounds[chunk.id],frustum.intersects(center:b.center,radius:b.radius){legacyVisible.append(chunk)}
            }
            visible=legacyVisible
        }
        let key=V15BoroughSourceKey(visible)
        if let epoch{
            if let reply=sourceMailbox.take(){
                // A changed visibility set or world epoch is not the
                // same immutable source generation. Drop stale replies.
                if reply.key==key && reply.epoch==epoch{
                    guard reply.succeeded else{
                        error=reply.sourceConflict ? "Borough conflicting source instance records":"Borough GPU allocation failed"
                        return false
                    }
                    buffer=reply.buffer;count=reply.count;previous=reply.key;sourceEpoch=epoch
                    // Keep the reservation until the render owner has
                    // published this buffer into the current generation.
                    publish?()
                    withExtendedLifetime(reply.reservation){}
                }
            }
            if previous != key || sourceEpoch != epoch{
                if visible.isEmpty{
                    buffer=nil;count=0;previous=key;sourceEpoch=epoch
                }else{
                    if !sourceMailbox.busy{
                        let bytes=visible.reduce(0){$0+$1.residentBytes}
                        // Input retention, deduplication array and output
                        // Metal storage. This is a bounded estimate, not RSS.
                        // Include a conservative per-instance offset map charge
                        // in addition to the retained source and output copies.
                        let records=visible.reduce(0){$0+$1.vertices.count/4}
                        let charge=max(1,bytes*3+records*32)
                        let finish:(() -> Void)?
                        if let reserveGPU{finish=reserveGPU(charge)}else{finish={}}
                        guard let finish else{error="Borough GPU allocation failed";return false}
                        let lease=V15PrimaryAllocationLease(finish)
                        let admitted=sourceMailbox.start(on:sourceQueue){
                            guard let plan=V15BoroughResidentSource.plan(visible) else{
                                return .init(key:key,epoch:epoch,buffer:nil,count:0,succeeded:false,
                                    sourceConflict:true,reservation:lease)
                            }
                            let next:MTLBuffer?
                            if plan.count==0{next=nil}
                            else if let target=device.makeBuffer(length:plan.bytes,options:.storageModeShared){
                                // Exclusively owned shared storage; publish
                                // only after all original records are written.
                                let pointer=target.contents().bindMemory(to:SIMD4<Float>.self,capacity:plan.vectorCount)
                                let destination=UnsafeMutableBufferPointer(start:pointer,count:plan.vectorCount)
                                next=plan.write(to:destination) ? target:nil
                            }else{next=nil}
                            return .init(key:key,epoch:epoch,buffer:next,count:plan.count,
                                succeeded:plan.count==0 || next != nil,sourceConflict:false,reservation:lease)
                        }
                        if !admitted{error="Borough GPU allocation failed";return false}
                    }
                    // Do not certify a different resident source set.
                    // Camera-only changes no longer restart preparation.
                    sourcePending=true;return false
                }
            }
        }else if previous != key{
            let vertices=V15BoroughSourceAssembly.build(visible)
            if vertices.isEmpty{buffer=nil;count=0;previous=key}
            else{
                let next=vertices.withUnsafeBufferPointer{p->MTLBuffer? in
                    guard let base=p.baseAddress else{return nil}
                    return allocate(p.count*16){device.makeBuffer(bytes:base,length:p.count*16,options:.storageModeShared)}
                }
                guard let next else{error="Borough GPU allocation failed";return false}
                buffer=next;count=vertices.count/4;previous=key
            }
        }
        sourceReady=true
        return true
    }

    // The HDR lease and actual camera are needed only here, not during
    // source residency reconciliation or background assembly.
    func encodePrepared(device:MTLDevice,command:MTLCommandBuffer,params:SIMD4<Float>,mode:SIMD4<Float>,
                        frameSlot:Int,reserveGPU:((Int)->(() -> Void)?)?=nil)->Draw?{
        guard sourceReady else{return nil}
        sourceReady=false
        func allocate(_ bytes:Int,_ make:()->MTLBuffer?)->MTLBuffer?{
            let finish:(() -> Void)?
            if let reserveGPU{guard let admitted=reserveGPU(bytes) else{return nil};finish=admitted}else{finish=nil}
            defer{finish?()}
            return make()
        }
        gpuBytes=(buffer?.length ?? 0)+scratchIndices.compactMap{$0}.reduce(0){$0+$1.length}+scratchArgs.compactMap{$0}.reduce(0){$0+$1.length}
        guard let buffer,count>0 else{return nil}
        guard scratchIndices.indices.contains(frameSlot) else{error="Invalid frame lease";return nil}
        let required=count*4
        if (scratchIndices[frameSlot]?.length ?? 0)<required {
            let capacity=max(4096,((required+4095)/4096)*4096)
            guard let next=allocate(capacity,{device.makeBuffer(length:capacity,options:.storageModePrivate)}) else{error="Borough compute scratch allocation failed";return nil}
            scratchIndices[frameSlot]=next
        }
        if scratchArgs[frameSlot]==nil {scratchArgs[frameSlot]=allocate(16){device.makeBuffer(length:16,options:.storageModeShared)}}
        guard let indices=scratchIndices[frameSlot],let args=scratchArgs[frameSlot],
              let compute=command.makeComputeCommandEncoder() else {
            error="Borough compute scratch allocation failed";return nil
        }
        let words=args.contents().assumingMemoryBound(to:UInt32.self)
        words[0]=30;words[1]=0;words[2]=0;words[3]=0
        var n=UInt32(count)
        var u=params,m=mode
        compute.setComputePipelineState(cull)
        compute.setBuffer(buffer,offset:0,index:0)
        compute.setBuffer(indices,offset:0,index:1)
        compute.setBuffer(args,offset:0,index:2)
        compute.setBytes(&n,length:4,index:3)
        compute.setBytes(&u,length:16,index:4)
        compute.setBytes(&m,length:16,index:5)
        let width=min(cull.maxTotalThreadsPerThreadgroup,max(1,cull.threadExecutionWidth)*4)
        compute.dispatchThreadgroups(MTLSize(width:(count+width-1)/width,height:1,depth:1),
                                    threadsPerThreadgroup:MTLSize(width:width,height:1,depth:1))
        compute.endEncoding()
        gpuBytes=buffer.length+scratchIndices.compactMap{$0}.reduce(0){$0+$1.length}+scratchArgs.compactMap{$0}.reduce(0){$0+$1.length}
        return Draw(source:buffer,indices:indices,args:args,candidates:count)
    }
    // Preserve the legacy diagnostic/preview entrypoint.
    func prepare(device:MTLDevice,command:MTLCommandBuffer,params:SIMD4<Float>,mode:SIMD4<Float>,pressure:UInt32,frameSlot:Int,reserveGPU:((Int)->(() -> Void)?)?=nil,
                 epoch:UInt64?=nil,readHints:V15StreamReadHints = .init(),publish:(()->Void)?=nil)->Draw?{
        guard prepareSource(device:device,params:params,mode:mode,pressure:pressure,reserveGPU:reserveGPU,
                            epoch:epoch,readHints:readHints,publish:publish) else{return nil}
        return encodePrepared(device:device,command:command,params:params,mode:mode,frameSlot:frameSlot,reserveGPU:reserveGPU)
    }

    func draw(_ prepared:Draw,encoder:MTLRenderCommandEncoder,params:SIMD4<Float>,mode:SIMD4<Float>) {
        var u=params,m=mode
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(prepared.source,offset:0,index:0)
        encoder.setVertexBytes(&u,length:16,index:1)
        encoder.setVertexBuffer(prepared.indices,offset:0,index:2)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.drawPrimitives(type:.triangle,indirectBuffer:prepared.args,indirectBufferOffset:0)
    }
}
