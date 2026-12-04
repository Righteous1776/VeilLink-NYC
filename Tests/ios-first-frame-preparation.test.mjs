import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const m=fs.readFileSync('Engine/Scene/js/main.js','utf8');
const code=m.slice(m.indexOf('function firstFramePipelineKey('),m.indexOf('async function initApp()'));
const {firstFramePipelineKey,classifyGPUFailure,instrumentWebGLStartup,withStartupViewport}=vm.runInNewContext(code+'\n({firstFramePipelineKey,classifyGPUFailure,instrumentWebGLStartup,withStartupViewport})',{performance});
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

test('temporary prewarm size is restored after success or failure, without CSS size change',async()=>{
 const calls=[],events=[],renderer={getSize(v){v.x=844;v.y=390;return v},setSize(...a){calls.push(a)}};
 const result=await withStartupViewport(renderer,{},async()=>{assert.deepEqual(calls,[[64,64,false]]);return 7},(n,d)=>events.push(n));
 assert.equal(result,7);assert.deepEqual(calls,[[64,64,false],[844,390,false]]);
 await assert.rejects(withStartupViewport(renderer,{},async()=>{throw Error('probe failed')},()=>{}),/probe failed/);
 assert.deepEqual(calls.slice(-2),[[64,64,false],[844,390,false]]);
 assert.deepEqual(events,['startup-probe-viewport','startup-viewport-restored']);
});
test('null MRT framebuffer fails before WeakMap and preserves backend error evidence',()=>{
 const events=[],gl={isContextLost:()=>true,getError:()=>37442};
 let calls=0;
 const renderer={backend:{gl,createProgram(){},state:{drawBuffers(){calls++}}},_renderObjectDirect(){},_createObjectPipeline(){}};
 instrumentWebGLStartup(renderer,(event,detail)=>events.push({event,detail}));
 assert.throws(()=>renderer.backend.state.drawBuffers({width:64,height:64,textures:[{}]},null),e=>e.nycGPUAllocationFailure===true);
 assert.equal(calls,0);assert.equal(events[0].event,'gpu-framebuffer-allocation-failure');
 assert.equal(events[0].detail.glError,37442);
 renderer.backend.state.drawBuffers({textures:null},null);
 renderer.backend.state.drawBuffers({textures:[{}]},{});
 assert.equal(calls,2);
});
test('startup postpass diagnostic provides shader and draw boundaries',()=>{
 const events=[],gl={isContextLost:()=>false};
 const renderer={backend:{gl,createProgram(){}},_renderObjectDirect(){this.backend.createProgram({stage:'fragment',code:'abc'})},_createObjectPipeline(){}};
 const instrument=instrumentWebGLStartup(renderer,(event,detail)=>events.push(event));
 renderer._renderObjectDirect({name:'SSR [ Reflections ]'},{name:'SSRNode.SSR'});
 assert.deepEqual(events,['gpu-postpass-begin','gpu-program-begin','gpu-program-end','gpu-program-progress','gpu-postpass-end']);
 instrument.finishStartup();events.length=0;
 renderer._renderObjectDirect({name:'SSR [ Reflections ]'},{name:'SSRNode.SSR'});
 assert.deepEqual(events,[]);
});
test('full-size scene target restored before first frame, no runtime resolution reduction',()=>{
 assert.match(m,/await withStartupViewport\(renderer,new THREE\.Vector2\(\),async\(\)=>\{/);
 assert.match(m,/scenePass\.setSize\(realSize\.x,realSize\.y\)/);
 assert.match(m,/lastGPUObject\.finishStartup\?\.\(\)/);
});
