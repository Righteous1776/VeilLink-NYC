import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const m=fs.readFileSync('Engine/Scene/js/main.js','utf8');
const code=m.slice(m.indexOf('class MobileFrameGovernor'),m.indexOf('async function initApp()'));
const Governor=vm.runInNewContext(code+'\nMobileFrameGovernor');
test('frame admission preserves normal device refresh and thermal/power throttling is reversible',()=>{
 const g=new Governor(120);
 assert.equal(g.targetFPS,120);assert.equal(g.admit(0),true);assert.equal(g.admit(3),false);
 g.update({thermal:2});assert.equal(g.targetFPS,30);assert.equal(g.admit(25),false);assert.equal(g.admit(34),true);
 g.update({thermal:0,lowPower:true});assert.equal(g.targetFPS,30);g.update({lowPower:false});assert.equal(g.targetFPS,120);
 g.update({active:false});assert.equal(g.admit(100),false);g.update({active:true});assert.equal(g.admit(100),true);
});
test('GPU backlog permits one in-flight frame and recovers on completion',async()=>{
 const g=new Governor(60);let finish;const pending=new Promise(r=>finish=r);
 assert.equal(g.admit(0),true);const p=g.track(pending,()=>assert.fail());assert.equal(g.admit(200),false);
 finish();await p;assert.equal(g.completed,1);assert.equal(g.admit(200),true);
});
test('device failure is terminal and frame callbacks cannot resume',async()=>{
 const g=new Governor(60),errors=[];await g.track(Promise.reject(Error('lost')),e=>errors.push(e.message));
 assert.deepEqual(errors,['lost']);assert.equal(g.closed,true);assert.equal(g.admit(500),false);
});
test('source connects native runtime and full-quality CI evidence',()=>{
 assert.match(m,/renderer\.onDeviceLost = info/);
 assert.match(m,/gpu-resource-census/);
 assert.match(m,/frameGovernor\.track\(drainGPU\('runtime-frame'\)/);
 assert.match(m,/nyc-native-runtime-state/);
 assert.match(fs.readFileSync('Apps/NYC-iOS/NYCGameScreen.swift','utf8'),/thermalStateDidChangeNotification/);
 assert.match(fs.readFileSync('Scripts/verify-black-box-export.py','utf8'),/no full-quality frame evidence/);
});
