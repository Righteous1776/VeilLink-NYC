import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {createHash} from 'node:crypto';
import {patchThreeRenderState} from '../Scripts/patch-three-render-state.mjs';
import {patchThreeCooperativeScene} from '../Scripts/patch-three-cooperative-scene.mjs';
const html=fs.readFileSync(process.env.NYC_BUNDLE || 'Build/City/index.html','utf8');
const delivered=[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m=>m[1]).find(s=>s.includes('var SunShadowNode = class extends ShadowNode'));
assert.ok(delivered,'r187 bundle missing');
const bundle=fs.readFileSync('Build/CityAudit/r187-before-render-state.js','utf8');
const patched=patchThreeRenderState(bundle);
const cooperative=patchThreeCooperativeScene(patched);
const expected='\n'+(cooperative+'\n').replaceAll('</script','<\\/script')+'\n';
const sha256=s=>createHash('sha256').update(s).digest('hex');
assert.equal(delivered.length,expected.length,'exact wrapped script length');
assert.equal(sha256(delivered),sha256(expected),'delivered script must exactly equal expected HTML-escaped tested patch');
function extract(source,marker,context,method,startMarker=''){
 const from=startMarker?source.indexOf(startMarker):0;
 const begin=source.indexOf(marker,from);
 const end=source.indexOf('\n    }\n',begin)+6;
 assert.ok(begin>=0&&end>begin);
 return vm.runInNewContext('({'+source.slice(begin,end)+'})',context)[method];
}
const error=Error('injected draw fault');
function postPassFixture(kind,source,fail=true,cleanupFails=false){
 let restored=0,draws=0;const state={};
 const renderer={getDrawingBufferSize(){return {width:64,height:64}},setMRT(){},setClearColor(){},setRenderTarget(){}};
 const ctx={_rendererState2:null,_rendererState3:null,_size3:{},_size4:{},RendererUtils:{resetRendererState(){return state},restoreRendererState(r,s){assert.equal(r,renderer);assert.equal(s,state);restored++;if(cleanupFails)throw Error('injected cleanup fault')}},_quadMesh2:{render(){draws++;if(fail)throw error}},_quadMesh3:{render(){draws++;if(fail)throw error}}};
 const host={camera:{matrixWorld:{},position:{}},_cameraWorldMatrix:{value:{copy(){}}},_cameraWorldPosition:{value:{copy(){}}},_noiseIndex:{value:0},_nMips:0,_renderTargetsHorizontal:[{}],setSize(){}};
 const method=extract(source,'    updateBefore(frame) {',ctx,'updateBefore',kind==='SSR'?'var SSRNode = class':'var BloomNode = class');
 return {run:()=>method.call(host,{renderer}),restored:()=>restored,draws:()=>draws};
}
// use exact r187 method anchors rather than transpiling mock code
for(const kind of ['SSR','Bloom'])test(kind+' original leak reproduced; patched finally restores state',()=>{
 const orig=postPassFixture(kind,bundle),fixed=postPassFixture(kind,patched);
 assert.throws(orig.run,e=>e===error);assert.equal(orig.restored(),0);
 assert.throws(fixed.run,e=>e===error);assert.equal(fixed.restored(),1);
});
function shadowFixture(source){
 const scene={name:'world',matrixWorldAutoUpdate:true,overrideMaterial:null};
 const shadow={camera:{layers:{mask:1}}},camera={layers:{mask:9}};
 const origDispatch=()=>{};let dispatch=origDispatch,restored=0;
 const renderer={shadowMap:{type:0},getRenderObjectFunction:()=>dispatch,setRenderObjectFunction:f=>dispatch=f,setClearColor(){},setRenderTarget(){}};
 const ctx={VSMShadowMap:3,_rendererState:null,resetRendererAndSceneState:()=>({overrideMaterial:scene.overrideMaterial}),restoreRendererAndSceneState(r,s,saved){s.overrideMaterial=saved.overrideMaterial;restored++}};
 const host={shadow,shadowMap:{},light:{},getShadowMaterial:()=>({}),getShadowRenderObjectFunction:()=>()=>{},renderShadow(){scene.name='Shadow map';throw error;}};
 const method=extract(source,'    updateShadow(frame) {',ctx,'updateShadow');
 return {run:()=>method.call(host,{renderer,scene,camera}),state:()=>[scene.name,scene.matrixWorldAutoUpdate,scene.overrideMaterial===null,shadow.camera.layers.mask,dispatch===origDispatch,restored]};
}
test('shadow cascade exception restores scene, dispatch and camera layer',()=>{
 const orig=shadowFixture(bundle),fixed=shadowFixture(patched);
 assert.throws(orig.run,e=>e===error);assert.deepEqual(orig.state(),['Shadow map',false,false,9,false,0]);
 assert.throws(fixed.run,e=>e===error);assert.deepEqual(fixed.state(),['world',true,true,1,true,1]);
});
function objectFixture(source){
 const override={isNodeMaterial:true,isShadowPassMaterial:true,forceSinglePass:false,colorNode:'oldColor',depthNode:'oldDepth',positionNode:'oldPosition',side:2,displacementMap:null,displacementScale:1,displacementBias:0};
 const material={allowOverride:true,positionNode:{isNode:true},shadowSide:null,side:2,transparent:true,forceSinglePass:false};
 const scene={overrideMaterial:override};
 const object={onBeforeRender(){},onAfterRender(){}};
 const renderer={_currentSourceMaterial:'oldSource',shadowMap:{type:0},_getShadowNodes(){return {colorNode:'newColor',depthNode:'newDepth',positionNode:'treePosition'}},_handleObjectFunction(){throw error;}};
 const ctx={BackSide:1,FrontSide:0,DoubleSide:2,VSMShadowMap:3,_shadowSide:[1,0,2]};
 const method=extract(source,'    renderObject(object, scene, camera, geometry, material, group, lightsNode, clippingContext = null, passId = null) {',ctx,'renderObject');
 return {run:()=>method.call(renderer,object,scene,{}, {},material,null,null),state:()=>[override.positionNode,override.colorNode,override.depthNode,override.side,renderer._currentSourceMaterial]};
}
test('shared shadow override does not leak tree-specific nodes after draw failure',()=>{
 const orig=objectFixture(bundle),fixed=objectFixture(patched);
 assert.throws(orig.run,e=>e===error);assert.equal(orig.state()[0],'treePosition');assert.equal(orig.state()[3],1);
 assert.throws(fixed.run,e=>e===error);assert.deepEqual(fixed.state(),['oldPosition','oldColor','oldDepth',2,'oldSource']);
});
test('complete patched r187 bundle remains parseable; drift rejected',()=>{
 new vm.Script(patched);assert.throws(()=>patchThreeRenderState('wrong revision'),/anchor/);
});
test('successful SSR/Bloom path keeps same draw count and restoration',()=>{
 for(const kind of ['SSR','Bloom']){
  const orig=postPassFixture(kind,bundle,false),fixed=postPassFixture(kind,patched,false);
  orig.run();fixed.run();assert.equal(fixed.draws(),orig.draws());assert.equal(orig.restored(),1);assert.equal(fixed.restored(),1);
 }
});

test('SSR and Bloom preserve the original error even when cleanup throws',()=>{
 for(const kind of ['SSR','Bloom']){
  const fixed=postPassFixture(kind,patched,true,true);
  assert.throws(fixed.run,e=>e===error);assert.equal(fixed.restored(),1);
  const cleanupOnly=postPassFixture(kind,patched,false,true);
  assert.throws(cleanupOnly.run,/injected cleanup fault/);
 }
});

test('cooperative actual bundle keeps exact original render methods and compiles',()=>{
 new vm.Script(cooperative);
 for(const marker of ['    _renderScene(scene, camera, useFrameBufferTarget = true) {','    _renderObjects(renderList, camera, scene, lightsNode, passId = null) {','    _renderTransparents(renderList, doublePassList, camera, scene, lightsNode) {']){
  const start=patched.indexOf(marker),end=patched.indexOf('\n    }\n',start)+6;
  assert.ok(start>=0&&end>start);assert.ok(cooperative.includes(patched.slice(start,end)));
 }
 assert.throws(()=>patchThreeCooperativeScene('wrong revision'),/anchor/);
});
test('exact generated cooperative object method preserves list order with bounded fences',async()=>{
 const calls=[],renderList=Array.from({length:130},(_,i)=>({object:{name:'object-'+i},material:{}}));
 const host={_currentRenderObjectFunction(o){calls.push(o.name)}};
 const method=extract(cooperative,'    async _nycRenderObjectsCooperative(',{performance:{now:()=>0}},'_nycRenderObjectsCooperative');
 await method.call(host,renderList,{},{},{},async(phase,count,name)=>calls.push('fence-'+count+'-'+name));
 assert.deepEqual(calls.filter(x=>x.startsWith('object-')),renderList.map(x=>x.object.name));
 assert.deepEqual(calls.filter(x=>x.startsWith('fence-')),['fence-1-object-0','fence-64-object-63','fence-128-object-127']);
});
