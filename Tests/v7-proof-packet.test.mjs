import test from 'node:test';import assert from 'node:assert/strict';
import {RenderEvidenceLedger} from '../Runtime/render-evidence.mjs';
import {buildProofPacket} from '../Runtime/v7-proof-packet.mjs';
const s={sessionID:'fixture',generation:2,epoch:3};
const req={sessionID:s.sessionID,generation:2,lifecycleEpoch:3,requestToken:4};
const pixels=Array.from({length:64},(_,i)=>i%256);
test('proof packet carries immutable completed sample and correlates checkpoint',()=>{
 const l=new RenderEvidenceLedger(s,'webgl2','original');l.setViewport(1,844,390);
 const t=l.submit({outcome:'verified',rgba:pixels});
 const snapshot={sessionID:s.sessionID,capturedFrameID:1,snapshotTick:8};
 assert.equal(buildProofPacket(l,req,snapshot,8),null);
 pixels[0]=255;l.finish(t,{gpuCompleted:true});
 const p=buildProofPacket(l,req,snapshot,8);assert.equal(p.rgba[0],0);assert.equal(p.requestToken,4);assert.equal(p.visualSampleID,undefined);
 assert.equal(buildProofPacket(l,{...req,lifecycleEpoch:4},snapshot,8),null);
 assert.equal(buildProofPacket(l,req,{...snapshot,capturedFrameID:9},8),null);
 l.setViewport(2,844,390);assert.equal(buildProofPacket(l,req,snapshot,8),null);
});
test('webgpu queue-only or absent pixels cannot construct positive proof',()=>{
 for(const backend of ['webgpu','webgl2']){
  const l=new RenderEvidenceLedger(s,backend,'original');l.setViewport(1,844,390);
  const t=l.submit({outcome:'verified',rgba:backend==='webgpu'?pixels:null});
  l.finish(t,{gpuCompleted:true});
  assert.equal(buildProofPacket(l,req,{sessionID:s.sessionID,capturedFrameID:1,snapshotTick:8},8),null);
 }
});
