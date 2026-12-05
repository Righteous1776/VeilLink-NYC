// Render evidence: no assumption that queue completion proves visible output.
// This module is not the active adapter until native A04/A05 integration.
export function classifySamples(rgba) {
  if (!(rgba instanceof Uint8Array) || rgba.length < 16 || rgba.length % 4) return {outcome:'unverified'};
  const levels=[];
  for (let i=0;i<rgba.length;i+=4) levels.push((54*rgba[i]+183*rgba[i+1]+19*rgba[i+2])/256);
  const lo=Math.min(...levels),hi=Math.max(...levels),mean=levels.reduce((a,b)=>a+b,0)/levels.length;
  // Uniform bright and dark/occluded samples are both inconclusive. Darkness
  // alone is NOT a fatal black screen. Only nonuniform positive evidence passes.
  const outcome=hi-lo>=3 && hi>=4 ? 'verified' : 'suspect';
  return {outcome,sampleCount:levels.length,minLuma:lo,maxLuma:hi,meanLuma:mean};
}
export function sampleWebGLFrame(gl,width,height) {
  if(!gl||gl.isContextLost())return {outcome:'failed',reason:'context-lost'};
  if(width!==gl.drawingBufferWidth||height!==gl.drawingBufferHeight||width<2||height<2)
    return {outcome:'unverified',reason:'viewport-mismatch'};
  const pixels=new Uint8Array(64);
  let previous,defaultRead,havePrevious=false,haveDefault=false,result={outcome:'unverified'};
  try {
    previous=gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);havePrevious=true;
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER,null);
    defaultRead=gl.getParameter(gl.READ_BUFFER);haveDefault=true;
    gl.readBuffer(gl.BACK);
    if(gl.getError()!==gl.NO_ERROR)throw Error('read-buffer');
    let i=0;
    for(const y of [.125,.375,.625,.875])for(const x of [.125,.375,.625,.875]){
      gl.readPixels(Math.floor(x*(width-1)),Math.floor(y*(height-1)),1,1,gl.RGBA,gl.UNSIGNED_BYTE,pixels.subarray(i,i+4));i+=4;
      if(gl.getError()!==gl.NO_ERROR)throw Error('read-pixels');
    }
    result={...classifySamples(pixels),rgba:Array.from(pixels)};
  }catch(error){result={outcome:gl.isContextLost()?'failed':'unverified',reason:String(error?.message||error)}}
  finally{
    // READ_BUFFER belongs to the currently bound read framebuffer.
    try{if(haveDefault)gl.readBuffer(defaultRead)}catch{result={outcome:'failed',reason:'read-buffer-restore'}}
    try{if(havePrevious)gl.bindFramebuffer(gl.READ_FRAMEBUFFER,previous)}catch{result={outcome:'failed',reason:'read-binding-restore'}}
  }
  return gl.isContextLost()?{outcome:'failed',reason:'context-lost'}:result;
}
export class RenderEvidenceLedger {
  constructor(scope,backend,quality){
    if(!scope||!['webgl2','webgpu'].includes(backend)||!['original','compatibility-direct'].includes(quality))throw Error('invalid render scope');
    this.scope={...scope};this.backend=backend;this.quality=quality;
    this.submitted=0;this.completed=0;this.pending=null;this.frame=null;this.viewport=null;this.sample=null;
  }
  setViewport(revision,width,height){
    if(!Number.isSafeInteger(revision)||revision<0||!Number.isSafeInteger(width)||!Number.isSafeInteger(height)||width<2||height<2)throw Error('invalid viewport');
    if(this.viewport && revision<=this.viewport.revision)throw Error('stale viewport');
    this.viewport={revision,width,height};this.frame=null;this.pending=null;this.sample=null;
  }
  submit(sample,{deferred=false}={}){
    if(this.pending||!this.viewport)throw Error('overlap or missing viewport');
    const visual=['verified','suspect','unverified','failed'].includes(sample?.outcome)?sample.outcome:'unverified';
    // A WebGPU completion never upgrades an absent image. A04 needs native or
    // actual readback evidence; this adapter has no WebGPU visual source yet.
    const outcome=this.backend==='webgpu'?'unverified':visual;
    // Preserve a copy of the exact readback. Native will classify independently.
    const rgba=Array.isArray(sample?.rgba)&&sample.rgba.length===64&&sample.rgba.every(v=>Number.isInteger(v)&&v>=0&&v<=255)?Object.freeze([...sample.rgba]):null;
    this.pending=Object.freeze({...this.scope,...this.viewport,id:++this.submitted,outcome,rgba,deferred:deferred===true});
    return this.pending;
  }
  finish(ticket,{gpuCompleted,contextLost=false,readback=null}={}){
    if(ticket!==this.pending)return null;
    this.pending=null;
    if(!gpuCompleted||contextLost||ticket.outcome==='failed')return null;
    // Deferred readback must be from the exclusive current frame's queued
    // pixel-pack buffer. Independently classify the actual bytes again.
    if(ticket.deferred){
      if(this.backend!=='webgl2'||!Array.isArray(readback?.rgba)||readback.rgba.length!==64||
         !readback.rgba.every(v=>Number.isInteger(v)&&v>=0&&v<=255))return null;
      const rgba=Object.freeze([...readback.rgba]);
      ticket={...ticket,rgba,outcome:classifySamples(Uint8Array.from(rgba)).outcome};
    }else if(readback!==null)return null;
    this.completed++;
    this.frame=Object.freeze({schemaVersion:2,sessionID:this.scope.sessionID,generation:this.scope.generation,
      lifecycleEpoch:this.scope.epoch,backend:this.backend,quality:this.quality,viewportRevision:ticket.revision,
      width:ticket.width,height:ticket.height,submittedFrames:this.submitted,completedFrames:this.completed,
      completionKind:'gpu-completed',visualEvidence:ticket.outcome,
      visualSampleID:ticket.outcome==='verified'?'gl-'+this.scope.generation+'-'+ticket.revision+'-'+ticket.id:null});
    this.sample=ticket.rgba;
    return this.frame;
  }
  invalidate(){this.pending=null;this.frame=null;this.sample=null}
}
export function chooseRenderQuality({explicitCompatibility=false}={}) {
  return explicitCompatibility===true?'compatibility-direct':'original';
}
