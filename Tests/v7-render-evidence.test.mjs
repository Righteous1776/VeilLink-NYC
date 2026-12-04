import test from 'node:test';
import assert from 'node:assert/strict';
import {classifySamples,sampleWebGLFrame,RenderEvidenceLedger,chooseRenderQuality} from '../Runtime/render-evidence.mjs';
const bytes=(...values)=>Uint8Array.from(values.flatMap(x=>[x,x,x,255]));
test('GPU05 midnight/occluded/bright controls are conservative',()=>{
 assert.equal(classifySamples(bytes(0,0,0,0)).outcome,'suspect');
 assert.equal(classifySamples(bytes(1,2,5,7)).outcome,'verified');
 assert.equal(classifySamples(bytes(255,255,255,255)).outcome,'suspect');
 assert.equal(classifySamples(bytes(20,30,110,220)).outcome,'verified');
 assert.equal(classifySamples(new Uint8Array()).outcome,'unverified');
});
function glMock(fail=false){
 const gl={drawingBufferWidth:844,drawingBufferHeight:390,READ_FRAMEBUFFER_BINDING:1,READ_BUFFER:2,READ_FRAMEBUFFER:3,BACK:4,NO_ERROR:0,RGBA:5,UNSIGNED_BYTE:6,
  current:'original',buffer:10,reads:0,lost:false,isContextLost(){return this.lost},
  getParameter(x){return x===1?this.current:this.buffer},bindFramebuffer(_,x){this.current=x},readBuffer(x){this.buffer=x},
  getError(){return 0},readPixels(x,y,w,h,fmt,type,dst){if(fail)throw Error('read error');dst.fill(++this.reads*7)}};
 return gl;
}
test('GPU03 readback synchronous; restore default read buffer and original read binding',()=>{
 const gl=glMock();assert.equal(sampleWebGLFrame(gl,844,390).outcome,'verified');assert.equal(gl.reads,16);assert.equal(gl.current,'original');assert.equal(gl.buffer,10);
 const bad=glMock(true);assert.equal(sampleWebGLFrame(bad,844,390).outcome,'unverified');assert.equal(bad.current,'original');assert.equal(bad.buffer,10);
 gl.lost=true;assert.equal(sampleWebGLFrame(gl,844,390).outcome,'failed');
 assert.equal(sampleWebGLFrame(glMock(),64,64).outcome,'unverified');
});
const scope={sessionID:'test-session',generation:1,epoch:2};
test('GPU02 resize invalidates old ticket, proof is full viewport only',()=>{
 const r=new RenderEvidenceLedger(scope,'webgl2','original');r.setViewport(1,64,64);const old=r.submit({outcome:'verified'});
 r.setViewport(2,844,390);assert.equal(r.finish(old,{gpuCompleted:true}),null);
 const next=r.submit({outcome:'verified'});assert.throws(()=>r.submit({outcome:'verified'}),/overlap/);
 const f=r.finish(next,{gpuCompleted:true});assert.equal(f.width,844);assert.equal(f.viewportRevision,2);assert.equal(f.completedFrames,1);assert.equal(f.quality,'original');
 assert.equal(r.finish(next,{gpuCompleted:true}),null);
});
test('GPU03 failed or lost completion never increments completed',()=>{
 const r=new RenderEvidenceLedger(scope,'webgl2','original');r.setViewport(1,844,390);
 assert.equal(r.finish(r.submit({outcome:'verified'}),{gpuCompleted:false}),null);
 assert.equal(r.finish(r.submit({outcome:'verified'}),{gpuCompleted:true,contextLost:true}),null);
 assert.equal(r.completed,0);
});
test('GPU04 WebGPU queue success without real readback is unverified',()=>{
 const r=new RenderEvidenceLedger(scope,'webgpu','original');r.setViewport(1,844,390);
 const f=r.finish(r.submit({outcome:'verified'}),{gpuCompleted:true});assert.equal(f.completedFrames,1);assert.equal(f.visualEvidence,'unverified');assert.equal(f.visualSampleID,null);
});
test('GPU06 no automatic quality downgrade; explicit label',()=>{
 assert.equal(chooseRenderQuality(),'original');assert.equal(chooseRenderQuality({explicitCompatibility:true}),'compatibility-direct');
 const r=new RenderEvidenceLedger(scope,'webgl2',chooseRenderQuality({explicitCompatibility:true}));r.setViewport(1,844,390);
 assert.equal(r.finish(r.submit({outcome:'verified'}),{gpuCompleted:true}).quality,'compatibility-direct');
});
