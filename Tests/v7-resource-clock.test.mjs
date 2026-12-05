import test from 'node:test';import assert from 'node:assert/strict';
import {ResourceRegistry,FixedSimulationClock} from '../Runtime/resource-clock.mjs';
test('RT01 equal 30/60/120Hz simulation time and deterministic fixture',()=>{
 const results=[];
 for(const rate of [30,60,120]){
  const c=new FixedSimulationClock();let x=0;c.setActive(true,0);
  for(let i=1;i<=rate*60;i++)c.advance(i*1000/rate,dt=>x+=12*dt);
  results.push({tick:c.tick,x,dropped:c.droppedSeconds});
 }
 assert.deepEqual(results.map(r=>r.tick),[3600,3600,3600]);
 assert.ok(results.every(r=>Math.abs(r.x-720)<1e-8&&r.dropped===0));
});
test('RT01 bounded catch-up, dropped time recorded; RT06 pause excludes background',()=>{
 const c=new FixedSimulationClock();c.setActive(true,0);
 assert.equal(c.advance(1000,()=>{}).steps,4);assert.ok(c.droppedSeconds>.9);
 c.setActive(false,1001);assert.equal(c.advance(900000,()=>assert.fail()).steps,0);
 c.setActive(true,900000);assert.equal(c.advance(900000+1000/60,()=>{}).steps,1);
 assert.equal(c.tick,5);
});
test('RT03 pressure while pending cannot evict even unused scratch',()=>{
 const r=new ResourceRegistry(1);let disposed=0;
 r.register('hdr',{kind:'scratch',bytes:100,rebuildable:true,dispose:()=>disposed++});
 const work=r.beginGPU();assert.deepEqual(r.memoryWarning(),{deferred:true,evicted:0});assert.equal(disposed,0);
 assert.equal(r.optionalWorkAllowed,false);assert.equal(r.beginGPU(),null);
 assert.equal(r.endGPU(work,true),true);assert.equal(r.trim().evicted,1);assert.equal(disposed,1);
 assert.equal(r.trim().evicted,0);r.clearPressure();assert.equal(r.optionalWorkAllowed,true);
});
test('RT03 pinned/currently leased/essential resources retained, unknown bytes stay unknown',()=>{
 const r=new ResourceRegistry(3);const keep=()=>assert.fail('disposed essential');
 r.register('world',{kind:'pinned',bytes:100,dispose:keep,rebuildable:true});
 r.register('active',{kind:'derived',bytes:200,dispose:keep,rebuildable:true});
 r.register('sound',{kind:'audio',dispose:keep});const a=r.acquire('active');
 assert.equal(r.memoryWarning().evicted,0);assert.equal(r.metrics().gpuProcessBytes,null);assert.equal(r.metrics().unknownBytes,1);
 assert.equal(r.release({...a}),false);assert.equal(r.release(a),true);assert.equal(r.release(a),false);
});
test('RT02 10000 synthetic region iterations retain bounded cache and high-water',()=>{
 const r=new ResourceRegistry(1);let disposed=0;
 r.register('world',{kind:'pinned',bytes:1000,dispose:()=>assert.fail()});
 for(let i=0;i<10000;i++){
  r.register('region-'+i,{kind:'derived',bytes:512,rebuildable:true,dispose:()=>disposed++});
  const lease=r.acquire('region-'+i);const w=r.beginGPU();
  assert.equal(r.memoryWarning().deferred,true);r.release(lease);r.endGPU(w,true);
  assert.equal(r.trim().evicted,1);r.clearPressure();
 }
 const m=r.metrics();assert.equal(m.live,1);assert.equal(m.highWaterCount,2);assert.equal(m.highWaterKnownBytes,1512);
 assert.equal(disposed,10000);assert.equal(m.knownBytes,1000);
});
test('RT03 uncertain GPU completion retires registry; failed dispose quarantined',()=>{
 const r=new ResourceRegistry(1);let attempts=0;
 r.register('bad',{kind:'scratch',rebuildable:true,dispose:()=>{attempts++;throw Error('bad disposal')}});
 r.trim();r.trim();assert.equal(attempts,1);assert.equal(r.metrics().quarantined,1);
 const w=r.beginGPU();assert.equal(r.endGPU(w,false),false);assert.equal(r.trim().deferred,true);
 assert.equal(r.beginGPU(),null);assert.equal(r.optionalWorkAllowed,false);
});

test('RT03 dispose callback cannot reenter acquisition or GPU work',()=>{
 const r=new ResourceRegistry(1);let disposed=0;
 r.register('cache',{kind:'derived',rebuildable:true,dispose:()=>{
   assert.equal(r.beginGPU(),null);assert.equal(r.trim().deferred,true);
   assert.throws(()=>r.register('new',{kind:'scratch',dispose:()=>{}}),/invalid resource/);
   assert.throws(()=>r.acquire('pinned'),/unavailable resource/);disposed++;
 }});
 r.register('pinned',{kind:'pinned',dispose:()=>assert.fail()});
 assert.equal(r.trim().evicted,1);assert.equal(disposed,1);assert.equal(r.metrics().live,1);
 assert.ok(r.beginGPU());
});
test('RT01 lifecycle transition cannot rewind simulation origin',()=>{
 const c=new FixedSimulationClock();c.setActive(true,100);c.advance(200,()=>{});
 assert.throws(()=>c.setActive(false,199),/time regression/);
 c.setActive(false,200);assert.throws(()=>c.setActive(true,199),/time regression/);
});

test('RT01 restore native persisted tick before active clock starts',()=>{
 const c=new FixedSimulationClock();c.restoreTick(600);c.setActive(true,0);
 let time=0;c.advance(1000/60,(_,t)=>time=t);assert.equal(c.tick,601);assert.ok(Math.abs(time-601/60)<=Number.EPSILON*Math.abs(601/60),'fixed-step time within one floating-point rounding unit');
 assert.throws(()=>c.restoreTick(0),/invalid restored/);
});

test('OMEGA locked proof advances exact one tick without treating idle time as lost interactive simulation',()=>{
 const c=new FixedSimulationClock();let steps=0;c.stepProof(100,()=>steps++);c.stepProof(10000,()=>steps++);
 assert.equal(steps,2);assert.equal(c.droppedSeconds,0);assert.equal(c.tick,2);
 c.setActive(true,10001);assert.equal(c.advance(10001+1000/60,()=>steps++).steps,1);
 assert.throws(()=>c.stepProof(10050,()=>{}),/proof clock/);
});
