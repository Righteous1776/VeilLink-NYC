// OMEGA runtime helpers. These never allocate renderer resources or change
// geometry, resolution, lighting, or the native proof contract.
export class FrameMutationQueue {
  constructor(limit=32){if(!Number.isSafeInteger(limit)||limit<1)throw Error('invalid intent limit');this.limit=limit;this.items=[];}
  enqueue(kind,action){
    if(typeof action!=='function'||typeof kind!=='string')throw Error('invalid render intent');
    // Coalesce adjacent absolute settings only; relative camera cycles retain order.
    const last=this.items[this.items.length-1];
    if(last?.kind===kind&&['mode','camera','time','teleport'].includes(kind)){this.items[this.items.length-1]={kind,action};return true;}
    if(this.items.length>=this.limit)return false;
    this.items.push({kind,action});return true;
  }
  flush(canRun){
    while(this.items.length&&canRun())this.items.shift().action();
  }
  clear(){this.items.length=0;}
}
export function inventoryGeometry(scene) {
  const geometries=new Set(),attributes=new Set(),buffers=new Set();
  let sourceBytes=0,attributeBytes=0,objects=0,instances=0,unknownAttributes=0;
  const add=a=>{
    if(!a)return;
    const key=a.isInterleavedBufferAttribute?a.data:a;
    if(!key||attributes.has(key))return;
    attributes.add(key);
    const array=key.array;
    if(!ArrayBuffer.isView(array)){unknownAttributes++;return;}
    attributeBytes+=array.byteLength;
    if(!buffers.has(array.buffer)){buffers.add(array.buffer);sourceBytes+=array.buffer.byteLength;}
  };
  scene.traverse(o=>{
    if(!o.geometry)return;
    objects++;
    const g=o.geometry;
    if(!geometries.has(g)){
      geometries.add(g);add(g.index);
      for(const a of Object.values(g.attributes||{}))add(a);
      for(const list of Object.values(g.morphAttributes||{}))for(const a of list)add(a);
    }
    if(o.isInstancedMesh){instances+=Number.isSafeInteger(o.count)&&o.count>=0?o.count:0;add(o.instanceMatrix);add(o.instanceColor);}
  });
  return Object.freeze({geometryCount:geometries.size,geometryObjects:objects,instances,geometryBuffers:buffers.size,
    geometrySourceBytes:sourceBytes,geometryAttributeBytes:attributeBytes,unknownAttributes});
}
// Known uncompressed attachment storage only, not device memory residency.
// Keep unknown types explicit and account for multisampling separately.
export function estimateRenderTarget(rt,T){
  if(!rt)return {attachmentBytes:0,multisampleEstimateBytes:0,unknownAttachments:0};
  const w=rt.width,h=rt.height,d=rt.depth||1;
  if(!Number.isSafeInteger(w)||!Number.isSafeInteger(h)||w<1||h<1)return {attachmentBytes:0,multisampleEstimateBytes:0,unknownAttachments:1};
  const typeBytes=new Map([[T.UnsignedByteType,1],[T.ByteType,1],[T.HalfFloatType,2],[T.UnsignedShortType,2],[T.ShortType,2],[T.FloatType,4],[T.UnsignedIntType,4],[T.IntType,4]]);
  const channels=new Map([[T.RedFormat,1],[T.RedIntegerFormat,1],[T.RGFormat,2],[T.RGIntegerFormat,2],[T.RGBAFormat,4],[T.RGBAIntegerFormat,4],[T.RGBFormat,3]]);
  let bytes=0,multisample=0,unknown=0;
  const samples=Number.isSafeInteger(rt.samples)&&rt.samples>1?rt.samples:0;
  const add=(tex,depth=false)=>{
    if(!tex){unknown++;return;}
    let b;
    if(depth){if(tex.format===T.DepthStencilFormat&&T.UnsignedInt248Type!==undefined&&tex.type===T.UnsignedInt248Type)b=4;else if(tex.format===T.DepthFormat)b=typeBytes.get(tex.type);}
    else {const c=tex.format===undefined?undefined:channels.get(tex.format),n=tex.type===undefined?undefined:typeBytes.get(tex.type);if(c&&n)b=c*n;}
    if(!b){unknown++;return;}
    const size=w*h*d*b;
    if(!Number.isSafeInteger(size)){unknown++;return;}
    bytes+=size;multisample+=size*samples;
    if(tex.generateMipmaps)unknown++; // mip and driver allocation not claimed
  };
  for(const tex of rt.textures||[rt.texture])add(tex);
  if(rt.depthBuffer)add(rt.depthTexture,true);
  return {attachmentBytes:bytes,multisampleEstimateBytes:multisample,unknownAttachments:unknown};
}
export class FrameTelemetry {
  constructor(now=()=>performance.now()){this.now=now;this.completed=0;this.interactiveCompleted=0;this.window=[];this.phase=null;this.lastFrameMs=0;this.maxFrameMs=0;this.lastPhaseMs=0;this.lastPhase='none';this.activeStart=null;this.activeLast=null;}
  begin(interactive){if(this.phase!==null)throw Error('telemetry frame overlap');const t=this.now();this.phase={started:t,interactive,last:t,stage:'begin'};}
  mark(stage){if(!this.phase)return;const t=this.now();this.lastPhase=this.phase.stage;this.lastPhaseMs=Math.max(0,t-this.phase.last);this.phase.last=t;this.phase.stage=stage;}
  finish(){if(!this.phase)throw Error('telemetry frame missing');const t=this.now(),p=this.phase;this.phase=null;this.completed++;this.lastFrameMs=Math.max(0,t-p.started);this.maxFrameMs=Math.max(this.maxFrameMs,this.lastFrameMs);
    if(p.interactive){this.interactiveCompleted++;this.activeStart??=p.started;this.activeLast=t;this.window.push({t,ms:this.lastFrameMs});if(this.window.length>120)this.window.shift();}
  }
  abort(){this.phase=null;}
  pauseInteractive(){this.activeStart=null;this.activeLast=null;this.window=[];}
  metrics(){
    const n=this.window.length,span=n>1?this.window[n-1].t-this.window[0].t:0;
    const sorted=this.window.map(x=>x.ms).sort((a,b)=>a-b);
    return {renderedFrames:this.completed,interactiveCompleted:this.interactiveCompleted,frameElapsedMs:Math.round(this.lastFrameMs),maxFrameElapsedMs:Math.round(this.maxFrameMs),
      phaseDurationMs:Math.round(this.lastPhaseMs),renderPhase:this.phase?.stage||this.lastPhase,measuredFPS:span>0?(n-1)*1000/span:null,
      frameP95Ms:n?Math.round(sorted[Math.ceil(n*.95)-1]):null,measurement:'completed GPU frames; interactive rolling window'};
  }
}
