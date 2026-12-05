// Candidate resource ownership policy. Bytes are estimates reported by adapters,
// not total GPU memory. Pinned/essential resources are never pressure-evicted.
const kinds=new Set(['pinned','in-use','scratch','derived','audio']);
export class ResourceRegistry {
  constructor(generation){
    if(!Number.isSafeInteger(generation)||generation<0)throw Error('invalid generation');
    this.generation=generation;this.items=new Map();this.work=null;this.retired=false;
    this.highWaterCount=0;this.highWaterKnownBytes=0;this.pressure=false;
    this.disposed=0;this.disposalErrors=0;this.trimming=false;
  }
  register(id,{kind,bytes=null,dispose,rebuildable=false}){
    if(this.retired||this.trimming||this.items.has(id)||!kinds.has(kind)||typeof dispose!=='function'||
       (bytes!==null&&(!Number.isSafeInteger(bytes)||bytes<0)))throw Error('invalid resource');
    const e={id,kind,bytes,dispose,rebuildable:rebuildable===true,leases:new Set(),failed:false};
    this.items.set(id,e);
    const m=this.metrics();this.highWaterCount=Math.max(this.highWaterCount,m.live);
    this.highWaterKnownBytes=Math.max(this.highWaterKnownBytes,m.knownBytes);
  }
  // Observe a borrowed renderer-owned resource; do not dispose it here.
  // Replacement is permitted only once prior GPU work is confirmed complete.
  observe(id,{kind,bytes=null,handle}){
    if(this.work||this.retired||this.trimming)throw Error('resource ownership busy');
    if(!['pinned','in-use','audio'].includes(kind)||!handle)throw Error('invalid borrowed resource');
    const old=this.items.get(id);
    if(old&&old.handle===handle)return;
    if(old&&(!old.borrowed||old.leases.size))throw Error('borrowed resource conflict');
    if(old)this.items.delete(id);
    this.register(id,{kind,bytes,dispose:()=>{throw Error('borrowed resource cannot be disposed')}});
    Object.assign(this.items.get(id),{borrowed:true,handle});
  }
  acquire(id){
    const e=this.items.get(id);if(this.retired||this.trimming||!e||e.failed)throw Error('unavailable resource');
    const lease=Object.freeze({id,generation:this.generation});e.leases.add(lease);return lease;
  }
  release(lease){
    return lease?.generation===this.generation&&this.items.get(lease.id)?.leases.delete(lease)===true;
  }
  beginGPU(){
    if(this.retired||this.trimming||this.work)return null;
    this.work=Object.freeze({generation:this.generation});return this.work;
  }
  endGPU(ticket,confirmed){
    if(ticket!==this.work||!ticket)return false;
    if(confirmed!==true){this.retired=true;return false;}
    this.work=null;return true;
  }
  evictable(e){
    return !e.failed&&e.leases.size===0&&e.rebuildable&&['scratch','derived'].includes(e.kind);
  }
  memoryWarning(){this.pressure=true;return this.trim();}
  trim(){
    if(this.work||this.retired||this.trimming)return {deferred:true,evicted:0};
    let count=0;this.trimming=true;
    try { for(const e of [...this.items.values()]){
      if(!this.evictable(e))continue;
      // Block acquisition/registration/GPU submission during synchronous disposal.
      // A failed disposal is quarantined, never retried on an uncertain handle.
      this.items.delete(e.id);
      try{e.dispose();this.disposed++;count++;}
      catch{e.failed=true;this.items.set(e.id,e);this.disposalErrors++;}
    } } finally {this.trimming=false;}
    return {deferred:false,evicted:count};
  }
  clearPressure(){if(!this.work&&!this.retired&&!this.trimming)this.pressure=false;}
  get optionalWorkAllowed(){return !this.retired&&!this.pressure&&!this.trimming;}
  metrics(){
    let knownBytes=0,unknownBytes=0,leases=0,quarantined=0;
    for(const e of this.items.values()){
      if(e.bytes===null)unknownBytes++;else knownBytes+=e.bytes;
      leases+=e.leases.size;if(e.failed)quarantined++;
    }
    return {generation:this.generation,live:this.items.size,knownBytes,unknownBytes,leases,quarantined,
      highWaterCount:this.highWaterCount,highWaterKnownBytes:this.highWaterKnownBytes,
      disposed:this.disposed,disposalErrors:this.disposalErrors,
      gpuProcessBytes:null,measurement:'registered-resource-estimates'};
  }
}
export class FixedSimulationClock {
  constructor(){this.step=1/60;this.maxSteps=4;this.tick=0;this.droppedSeconds=0;this.last=null;this.accumulator=0;this.active=false;}
  restoreTick(tick){
    if(this.active||this.last!==null||!Number.isSafeInteger(tick)||tick<0)throw Error('invalid restored simulation tick');
    this.tick=tick;
  }
  setActive(active,now){
    if(!Number.isFinite(now)||now<0)throw Error('invalid time');
    if(this.last!==null&&now<this.last)throw Error('time regression');
    if(this.active===active)return;
    this.active=active;this.last=now;this.accumulator=0;
  }
  // Locked proof is a deterministic single tick, not elapsed interactive
  // wall time. Idle startup/proof gaps must never inflate dropped time.
  stepProof(now,simulate){
    if(!Number.isFinite(now)||now<0||this.active||(this.last!==null&&now<this.last))throw Error('invalid proof clock');
    this.last=now;this.accumulator=0;
    simulate(this.step,(this.tick+1)*this.step);this.tick++;
    return {steps:1,tick:this.tick,alpha:0};
  }
  advance(now,simulate){
    if(!Number.isFinite(now)||now<0)throw Error('invalid time');
    if(!this.active)return {steps:0,tick:this.tick,alpha:0};
    if(now<this.last)throw Error('time regression');
    this.accumulator+=(now-this.last)/1000;this.last=now;
    const available=Math.floor((this.accumulator+1e-9)/this.step);
    const count=Math.min(available,this.maxSteps);
    const dropped=available-count;this.droppedSeconds+=dropped*this.step;
    this.accumulator=Math.max(0,this.accumulator-available*this.step);
    for(let i=0;i<count;i++){simulate(this.step,(this.tick+1)*this.step);this.tick++;}
    return {steps:count,tick:this.tick,alpha:this.accumulator/this.step};
  }
}
