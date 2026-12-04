import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const m=fs.readFileSync('Engine/Scene/js/main.js','utf8');
const code=m.slice(m.indexOf('function firstFramePipelineKey('),m.indexOf('async function initApp()'));
const {firstFramePipelineKey,classifyGPUFailure,instrumentWebGLStartup}=vm.runInNewContext(code+'\n({firstFramePipelineKey,classifyGPUFailure,instrumentWebGLStartup})');
test('compile representatives cannot merge incompatible vertex layouts',()=>{
 const obj={type:'Mesh',geometry:{attributes:{position:{itemSize:3,array:new Float32Array(3)}}},material:{uuid:'x'},receiveShadow:true};
 const tree={...obj,geometry:{attributes:{...obj.geometry.attributes,aTree:{itemSize:4,array:new Float32Array(4)}}}};
 assert.notEqual(firstFramePipelineKey(obj),firstFramePipelineKey(tree));
 assert.notEqual(firstFramePipelineKey(obj),firstFramePipelineKey({...obj,receiveShadow:false}));
 assert.equal(firstFramePipelineKey(obj),firstFramePipelineKey({...obj}));
});
test('context loss and shader allocation failure are terminal, not same-context fallback',()=>{
 assert.equal(classifyGPUFailure({isContextLost:()=>true},Error('shader')),'context-lost');
 assert.equal(classifyGPUFailure({isContextLost:()=>false},{nycGPUAllocationFailure:true}),'allocation-failed');
 assert.equal(classifyGPUFailure(null,Error('other')),'render-error');
});
test('backend diagnostic identifies failed shader and last object without shader source',()=>{
 const events=[],gl={isContextLost:()=>false};
 const renderer={backend:{gl,createProgram(){throw Error('WebGLShader allocation failed')}},_renderObjectDirect(){},_createObjectPipeline(){}};
 const last=instrumentWebGLStartup(renderer,(event,detail)=>events.push({event,detail}));
 renderer._renderObjectDirect({name:'Tree',geometry:{attributes:{aTree:{}}}},{type:'TreeMaterial'});
 assert.throws(()=>renderer.backend.createProgram({stage:'vertex',code:'secret shader'}),e=>e.nycGPUAllocationFailure);
 assert.equal(last().name,'Tree');assert.equal(events[0].event,'gpu-program-failure');
 assert.equal(events[0].detail.sourceLength,13);assert.equal('code' in events[0].detail,false);
});
test('startup compile maintains full postfx and restores original shadow updating',()=>{
 assert.match(m,/await drainGPU\('empty-postfx'\)/);
 assert.match(m,/await drainGPU\('compile-' /);
 assert.match(m,/shadow\.autoUpdate=false;shadow\.needsUpdate=false/);
 assert.match(m,/shadow\.autoUpdate=previousShadow\[0\];shadow\.needsUpdate=true/);
 assert.match(m,/reason!=='render-error' \|\| isIOS26/);
 assert.match(m,/startup-compile-completed/);
});
