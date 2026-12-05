import test from 'node:test';import assert from 'node:assert/strict';
import {V7LiveFrames} from '../Runtime/v7-live-frames.mjs';
const scope={sessionID:'S',generation:2,epoch:1},req={sessionID:'S',generation:2,lifecycleEpoch:1,requestToken:1};
function gl(){return {drawingBufferWidth:844,drawingBufferHeight:390,READ_FRAMEBUFFER_BINDING:1,READ_BUFFER:2,READ_FRAMEBUFFER:3,BACK:4,NO_ERROR:0,RGBA:5,UNSIGNED_BYTE:6,reads:0,isContextLost(){return false},getParameter(){return null},bindFramebuffer(){},readBuffer(){},getError(){return 0},readPixels(x,y,w,h,f,t,d){d.fill(++this.reads*7)}}}
test('live adapter reads only requested actual draw and waits for fence',async()=>{
 const g=gl(),a=new V7LiveFrames(scope,g);let resolve;
 const pending=a.probe(req);
 const job=a.finish(a.begin(1,844,390),()=>new Promise(r=>resolve=r),{activeMode:'car'},1);
 assert.equal(g.reads,16);assert.equal(a.begin(1,844,390),null);
 let settled=false;pending.then(()=>settled=true);await Promise.resolve();assert.equal(settled,false);
 resolve();await job;const p=await pending;assert.equal(p.completedFrames,1);assert.equal(p.checkpoint.capturedFrameID,1);assert.equal(p.rgba.length,64);
 await a.finish(a.begin(1,844,390),async()=>{}, {},2);assert.equal(g.reads,16);
});
test('stopped generation cannot deliver an in-flight proof',async()=>{
 const a=new V7LiveFrames(scope,gl());let resolve;const p=a.probe(req);
 const job=a.finish(a.begin(1,844,390),()=>new Promise(r=>resolve=r),{},1);
 a.stop();assert.equal(await p,null);resolve();assert.equal((await job).status,'discarded');assert.equal(a.begin(1,844,390),null);
});

test('maintenance cancellation retires the proof request, not a healthy GPU lane',async()=>{
 const a=new V7LiveFrames(scope,gl());let resolve;
 const first=a.probe(req);const job=a.finish(a.begin(1,844,390),()=>new Promise(r=>resolve=r),{},1);
 a.cancelProbe();assert.equal(await first,null);
 const second=a.probe({...req,requestToken:2});resolve();await job;
 await a.finish(a.begin(1,844,390),async()=>{}, {},2);
 assert.equal((await second).completedFrames,2);
});
test('resize cannot invalidate a still running frame ticket',async()=>{
 const a=new V7LiveFrames(scope,gl());let resolve;const p=a.probe(req);
 const job=a.finish(a.begin(1,844,390),()=>new Promise(r=>resolve=r),{},1);
 assert.equal(a.begin(2,844,390),null);resolve();await job;assert.equal((await p).viewportRevision,1);
});

test('live frames hold actual registry GPU ticket until confirmed fence',async()=>{
 const {ResourceRegistry}=await import('../Runtime/resource-clock.mjs');
 const registry=new ResourceRegistry(2),a=new V7LiveFrames(scope,gl(),registry);
 let freed=0,resolve;
 registry.register('scratch',{kind:'scratch',rebuildable:true,dispose:()=>freed++});
 const work=a.begin(1,844,390);
 const job=a.finish(work,()=>new Promise(r=>resolve=r),{},1);
 assert.equal(registry.memoryWarning().deferred,true);assert.equal(freed,0);
 resolve();await job;assert.equal(registry.trim().evicted,1);assert.equal(freed,1);
 const pinned={};registry.observe('hdr',{kind:'in-use',handle:pinned,bytes:128});
 assert.equal(registry.trim().evicted,0);assert.equal(registry.metrics().knownBytes,128);
 registry.observe('hdr',{kind:'in-use',handle:{},bytes:256});assert.equal(registry.metrics().knownBytes,256);
});

function pboGL(){
 const g=gl(), state=new Map([[11,'old-pbo'],[12,4],[13,0],[14,0],[15,0],[1,'old-fbo'],[2,10]]);
 Object.assign(g,{PIXEL_PACK_BUFFER:10,PIXEL_PACK_BUFFER_BINDING:11,PACK_ALIGNMENT:12,PACK_ROW_LENGTH:13,PACK_SKIP_PIXELS:14,PACK_SKIP_ROWS:15,STREAM_READ:16,
  bytes:new Uint8Array(64),downloads:0,deleted:0,getParameter:k=>state.get(k),
  bindFramebuffer:(_,v)=>state.set(1,v),readBuffer:v=>state.set(2,v),bindBuffer:(_,v)=>state.set(11,v),pixelStorei:(k,v)=>state.set(k,v),
  createBuffer:()=>({id:1}),bufferData(){},deleteBuffer(){this.deleted++},
  readPixels(x,y,w,h,f,t,offset){assert.equal(typeof offset,'number');this.bytes.fill(++this.reads*7,offset,offset+4)},
  getBufferSubData(t,offset,dst){this.downloads++;dst.set(this.bytes)}
 });return g;
}
test('OMEGA async PBO uses actual frame before fence, downloads only after fence and restores bindings',async()=>{
 const g=pboGL(),a=new V7LiveFrames(scope,g);let resolve;
 const p=a.probe(req),job=a.finish(a.begin(1,844,390),()=>new Promise(r=>resolve=r),{},1);
 assert.equal(g.reads,16);assert.equal(g.downloads,0);assert.equal(g.getParameter(11),'old-pbo');assert.equal(g.getParameter(1),'old-fbo');assert.equal(g.getParameter(12),4);
 resolve();await job;assert.equal(g.downloads,1);assert.equal(g.deleted,1);assert.equal((await p).rgba.length,64);
});
test('OMEGA retired PBO request cannot read back or publish after fence',async()=>{
 const g=pboGL(),a=new V7LiveFrames(scope,g);let resolve;
 const p=a.probe(req),job=a.finish(a.begin(1,844,390),()=>new Promise(r=>resolve=r),{},1);
 a.stop();resolve();assert.equal((await job).status,'discarded');assert.equal(await p,null);assert.equal(g.downloads,0);assert.equal(g.deleted,1);
});
test('OMEGA PBO allocation failure retires lane without forged or sync fallback proof',async()=>{
 const g=pboGL(),a=new V7LiveFrames(scope,g);g.createBuffer=()=>null;
 const p=a.probe(req);await assert.rejects(a.finish(a.begin(1,844,390),async()=>{}, {},1),/PBO allocation/);
 assert.equal(await p,null);assert.equal(g.reads,0);assert.equal(a.ledger.completed,0);assert.equal(a.closed,true);
});

test('OMEGA proof received after frame admission is deferred to the next actual draw',async()=>{
 const g=gl(),a=new V7LiveFrames(scope,g),first=a.begin(1,844,390),p=a.probe(req);
 await a.finish(first,async()=>{}, {},1);assert.equal(g.reads,0);
 await a.finish(a.begin(1,844,390),async()=>{}, {},2);const result=await p;assert.equal(result.completedFrames,2);assert.equal(result.simulationTick,2);
});
