import test from 'node:test';import assert from 'node:assert/strict';
import {LifecycleGPUQueue} from '../Runtime/lifecycle-gpu.mjs';
const scope={sessionID:'test',generation:1,epoch:1};
const latch=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve}};
for(const kind of ['frame','maintenance','resize'])test('LC02/03/04 suspension isolates pending '+kind,async()=>{
 const q=new LifecycleGPUQueue(scope),t=q.begin(kind),d=latch();let commits=0;
 const p=q.execute(t,async()=>d.promise,()=>commits++);
 assert.equal(q.begin('frame'),null);
 assert.deepEqual(q.suspend(),{rebuild:true});assert.equal(t.signal.aborted,true);
 assert.equal(q.resume({...scope,epoch:3}),false);
 assert.equal(q.begin('frame'),null);d.resolve(1);
 assert.deepEqual(await p,{status:'discarded'});assert.equal(commits,0);
 assert.equal(q.resume({...scope,epoch:3}),false);
 const fresh=new LifecycleGPUQueue({...scope,generation:2,epoch:0});
 assert.ok(fresh.begin('frame'));
});
test('LC05 idle pause/resume requires fresh epoch and rejects stale ticket',async()=>{
 const q=new LifecycleGPUQueue(scope),t=q.begin('frame');
 assert.equal((await q.execute(t,async()=>1,()=>{})).status,'completed');
 assert.deepEqual(q.suspend(),{rebuild:false});
 assert.equal(q.resume(scope),false);assert.equal(q.resume({...scope,epoch:2}),true);
 assert.throws(()=>q.checkpoint(t),/stale/);assert.ok(q.begin('resize'));
});
test('LC04 exception makes lane terminal; no overlap',async()=>{
 const q=new LifecycleGPUQueue(scope),t=q.begin('maintenance');
 await assert.rejects(q.execute(t,async()=>{throw Error('device lost')},()=>assert.fail()),/device lost/);
 assert.equal(q.begin('frame'),null);assert.equal(q.resume({...scope,epoch:2}),false);
});

test('LC04 a GPU ticket can only execute once even before resolution',async()=>{
 const q=new LifecycleGPUQueue(scope),t=q.begin('frame'),d=latch();let commits=0;
 const p=q.execute(t,async()=>d.promise,()=>commits++);
 await assert.rejects(q.execute(t,async()=>assert.fail('duplicate work'),()=>assert.fail()),/already executing/);
 assert.equal(q.begin('resize'),null);d.resolve(1);assert.equal((await p).status,'completed');assert.equal(commits,1);
});
