import {RenderEvidenceLedger} from './render-evidence.mjs';
import {enqueueFrameReadback} from './v7-pbo-readback.mjs';
import {LifecycleGPUQueue} from './lifecycle-gpu.mjs';
import {buildProofPacket} from './v7-proof-packet.mjs';

// One native request, one next actual draw, one confirmed fence. No cached
// proof from another frame. No readback outside the drawing callback.
export class V7LiveFrames {
  constructor(scope,gl,registry=null){
    if(!gl)throw Error('V7 live WebGL2 proof requires actual GL');
    this.scope=Object.freeze({...scope});this.gl=gl;
    this.ledger=new RenderEvidenceLedger(scope,'webgl2','original');
    this.queue=new LifecycleGPUQueue(scope);
    this.request=null;this.closed=false;this.lastToken=0;this.registry=registry;this.resourceTicket=null;
  }
  probe(request){
    if(this.closed||this.request||request?.sessionID!==this.scope.sessionID||
       request.generation!==this.scope.generation||request.lifecycleEpoch!==this.scope.epoch||
       !Number.isSafeInteger(request.requestToken)||request.requestToken<=this.lastToken)
      return Promise.resolve(null);
    this.lastToken=request.requestToken;
    return new Promise(resolve=>{this.request={request,resolve};});
  }
  begin(revision,width,height){
    if(this.closed||this.queue.current)return null;
    if(this.ledger.viewport?.revision!==revision)this.ledger.setViewport(revision,width,height);
    const work=this.queue.begin('frame');
    if(work&&this.registry){this.resourceTicket=this.registry.beginGPU();if(!this.resourceTicket){this.stop();throw Error('resource work overlap');}}
    return work;
  }
  finish(work,drain,snapshot,tick){
    const request=this.request;
    let capture,ticket;
    try{
      capture=request?enqueueFrameReadback(this.gl,this.ledger.viewport.width,this.ledger.viewport.height):null;
      ticket=this.ledger.submit({outcome:'unverified'},{deferred:!!capture});
    }catch(error){capture?.close();this.stop();throw error;}
    const lease=this.resourceTicket;
    return this.queue.execute(work,async(_,check)=>{
      await drain();check();if(this.gl.isContextLost())throw Error('V7 context lost after fence');
      return capture?capture.collect():null;
    },readback=>{
      if(this.registry&&!this.registry.endGPU(lease,true))throw Error('resource completion mismatch');
      this.resourceTicket=null;
      const f=this.ledger.finish(ticket,{gpuCompleted:true,readback});
      if(!f)throw Error('V7 frame completion rejected');
      if(request&&this.request===request){
        const packet=buildProofPacket(this.ledger,request.request,{...snapshot,sessionID:this.scope.sessionID,capturedFrameID:f.completedFrames,snapshotTick:tick},tick);
        this.request=null;request.resolve(packet);
      }
    }).catch(error=>{if(this.registry&&this.resourceTicket)this.registry.endGPU(this.resourceTicket,false);this.stop();throw error;})
      .finally(()=>capture?.close());
  }
  cancelProbe(){const r=this.request;this.request=null;r?.resolve(null);}
  stop(){
    this.closed=true;this.queue.retire();this.ledger.invalidate();
    if(this.registry&&this.resourceTicket)this.registry.endGPU(this.resourceTicket,false);
    this.resourceTicket=null;this.cancelProbe();
  }
}
