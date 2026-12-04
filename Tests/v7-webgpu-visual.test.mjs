import test from 'node:test';import assert from 'node:assert/strict';
import {captureWebGPUFrame} from '../Runtime/webgpu-visual-evidence.mjs';
globalThis.GPUTextureUsage={COPY_SRC:1};globalThis.GPUBufferUsage={COPY_DST:1,MAP_READ:2};globalThis.GPUMapMode={READ:1};
const fixture=(format='bgra8unorm',err=null)=>{
 const tex={format,width:844,height:390,usage:1},copies=[];let destroyed=0,mapped=false,submitted=false;
 const bytes=Uint8Array.from(Array.from({length:16},(_,i)=>[i*10,20,50,255]).flat());
 const buffer={get mapState(){return mapped?'mapped':'unmapped'},mapAsync:async()=>{mapped=true},getMappedRange:()=>bytes.buffer,unmap(){mapped=false},destroy(){destroyed++}};
 const device={lost:new Promise(()=>{}),pushErrorScope(){},popErrorScope:async()=>err,createBuffer:()=>buffer,
  createCommandEncoder:()=>({copyTextureToBuffer(a,b,c){copies.push([a,b,c])},finish:()=>({})}),
  queue:{submit(){submitted=true},onSubmittedWorkDone:async()=>{}}};
 return {device,context:{getCurrentTexture:()=>tex},copies,tex,destroyed:()=>destroyed,submitted:()=>submitted};
};
test('WebGPU copies all sixteen points synchronously, awaits mapping, swizzles BGRA and releases buffer',async()=>{
 const f=fixture();const p=captureWebGPUFrame(f.device,f.context,844,390);
 assert.equal(f.copies.length,16);assert.equal(f.submitted(),true);
 assert.deepEqual(f.copies.map(c=>c[1].offset),Array.from({length:16},(_,i)=>i*4));
 const sample=await p;assert.equal(sample.outcome,'verified');assert.deepEqual(sample.rgba.slice(0,4),[50,20,0,255]);assert.equal(f.destroyed(),1);
});
test('WebGPU validation errors and wrong viewport cannot become positive proof',async()=>{
 const a=fixture('rgba8unorm',Error('bad copy'));
 assert.equal((await captureWebGPUFrame(a.device,a.context,844,390)).outcome,'unverified');assert.equal(a.destroyed(),1);
 const b=fixture();assert.equal((await captureWebGPUFrame(b.device,b.context,64,64)).outcome,'unverified');assert.equal(b.copies.length,0);
});
