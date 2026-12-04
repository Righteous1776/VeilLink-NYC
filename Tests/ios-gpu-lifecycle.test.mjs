import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const main=fs.readFileSync('Engine/Scene/js/main.js','utf8');
const light=fs.readFileSync('Engine/Scene/js/lighting.js','utf8');
const code=main.slice(main.indexOf('class GPUWorkGate'),main.indexOf('async function initApp()'));
const Gate=vm.runInNewContext(code+'\nGPUWorkGate');
const deferred=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b});return {promise,resolve,reject}};
test('exclusive GPU lane coalesces pending requests and never overlaps',async()=>{
 const latch=deferred(),calls=[],errors=[]; let active=0,peak=0;
 const gate=new Gate(async value=>{calls.push(value);active++;peak=Math.max(peak,active);if(value==='golden')await latch.promise;active--;},e=>errors.push(e));
 const p=gate.request('golden'); gate.request('midday');gate.request('midnight');assert.equal(gate.busy,true);
 latch.resolve();await p;assert.deepEqual(calls,['golden','midnight']);assert.equal(peak,1);assert.equal(gate.busy,false);assert.deepEqual(errors,[]);
});
test('paused lane retains only latest intent and closed lane never restarts',async()=>{
 const calls=[],gate=new Gate(async v=>calls.push(v),()=>assert.fail());
 gate.setPaused(true);gate.request('one');gate.request('two');assert.deepEqual(calls,[]);
 await gate.setPaused(false);assert.deepEqual(calls,['two']);gate.close();await gate.request('three');assert.deepEqual(calls,['two']);
});
test('GPU error permanently closes lane without committing next preset',async()=>{
 const d=deferred(),calls=[],errors=[];const gate=new Gate(async v=>{calls.push(v);await d.promise;},e=>errors.push(e.message));
 const p=gate.request('first');gate.request('second');d.reject(Error('device lost'));await p;await gate.request('third');
 assert.deepEqual(calls,['first']);assert.deepEqual(errors,['device lost']);assert.equal(gate.closed,true);assert.equal(gate.busy,false);
});
test('PMREM release frees scratch but keeps output texture and original renderer',()=>{
 const start=light.indexOf('  releaseEnvironmentScratch() {'),end=light.indexOf('\n  }\n',start)+4;
 const method=vm.runInNewContext('({'+light.slice(start,end)+'})').releaseEnvironmentScratch;
 let freed=0;const target={texture:{}};const host={pmremGenerator:{dispose(){freed++}},envRenderTarget:target};
 method.call(host);method.call(host);assert.equal(freed,1);assert.equal(host.pmremGenerator,null);assert.equal(host.envRenderTarget,target);
 assert.match(light,/finally \{[\s\S]*?this\.releaseEnvironmentScratch\(\);/);
 assert.match(main,/if \(lightingGate\?\.busy \|\| \(isIOS26 && document\.hidden\)\)/);
 assert.match(main,/if \(lightingGate\?\.busy\) return false/);
});
