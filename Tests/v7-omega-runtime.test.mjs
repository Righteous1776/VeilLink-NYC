import test from 'node:test';import assert from 'node:assert/strict';
import {FrameMutationQueue,inventoryGeometry,estimateRenderTarget,FrameTelemetry} from '../Runtime/v7-omega-runtime.mjs';
test('OMEGA scene mutations execute only between owned frames, preserve order and bound queue',()=>{
 const q=new FrameMutationQueue(3),calls=[];let allowed=false;
 q.enqueue('camera',()=>calls.push(1));q.enqueue('camera',()=>calls.push(2));q.enqueue('cycle',()=>calls.push(3));q.enqueue('cycle',()=>calls.push(4));assert.equal(q.enqueue('cycle',()=>{}),false);
 q.flush(()=>allowed);assert.deepEqual(calls,[]);allowed=true;q.flush(()=>allowed);assert.deepEqual(calls,[2,3,4]);
});
test('OMEGA geometry inventory deduplicates shared/interleaved data and counts instanced attributes',()=>{
 const shared={array:new Float32Array(12)},inter={data:shared,isInterleavedBufferAttribute:true},g={attributes:{position:inter,normal:inter},index:{array:new Uint16Array(6)}};
 const mesh={geometry:g,isInstancedMesh:true,count:3,instanceMatrix:{array:new Float32Array(48)}};
 const got=inventoryGeometry({traverse:fn=>[mesh,{geometry:g}].forEach(fn)});
 assert.equal(got.geometryCount,1);assert.equal(got.geometryObjects,2);assert.equal(got.geometrySourceBytes,252);assert.equal(got.geometryAttributeBytes,252);assert.equal(got.instances,3);
});
test('OMEGA target estimates retain unknown attachments and separate MSAA',()=>{
 const T={UnsignedByteType:1,HalfFloatType:2,UnsignedIntType:3,RGBAFormat:4,DepthFormat:5};
 const got=estimateRenderTarget({width:10,height:20,samples:4,textures:[{type:2,format:4},{type:99,format:4}],depthBuffer:true,depthTexture:{type:3,format:5}},T);
 assert.equal(got.attachmentBytes,2400);assert.equal(got.multisampleEstimateBytes,9600);assert.equal(got.unknownAttachments,1);
});
test('OMEGA telemetry excludes locked proof from measured interactive FPS',()=>{
 let now=0;const t=new FrameTelemetry(()=>now);
 t.begin(false);now=5000;t.finish();assert.equal(t.metrics().measuredFPS,null);
 t.begin(true);now+=20;t.mark('scene');now+=20;t.finish();
 t.begin(true);now+=40;t.finish();assert.equal(t.metrics().measuredFPS,25);assert.equal(t.metrics().renderedFrames,3);
 t.pauseInteractive();assert.equal(t.metrics().measuredFPS,null);
});
