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
