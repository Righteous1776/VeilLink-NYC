import test from 'node:test';import assert from 'node:assert/strict';
import {stageV7OriginalFrame,stageV7SunShadow} from '../Runtime/v7-staged-frame.mjs';
function fixture(){
 const calls=[];let target=null,mrt=null;
 const renderer={toneMapping:7,outputColorSpace:'srgb',xr:{enabled:true},getRenderTarget:()=>target,getMRT:()=>mrt,setRenderTarget:x=>target=x,setMRT:x=>mrt=x,getDrawingBufferSize:v=>Object.assign(v,{x:844,y:390})};
 const scenePass={camera:{},setup({renderer:r}){assert.equal(r,renderer);calls.push('setup')},updateBefore({renderer:r}){assert.equal(r.toneMapping,0);assert.equal(r.xr.enabled,false);calls.push('scene')}};
 const original=scenePass.updateBefore;
 const renderPipeline={render(){calls.push('postfx');scenePass.updateBefore({renderer});}};
 const args={renderer,scenePass,renderPipeline,THREE:{REVISION:'187',NoToneMapping:0,ColorManagement:{workingColorSpace:'linear'},Vector2:class{}},check(){},drain:async(label)=>calls.push(label),emit:()=>{}};
 return {args,calls,original,renderer,scenePass};
}
test('actual pass sequence, exact one scene update, fence before original graph, restore state',async()=>{
 const f=fixture();await stageV7OriginalFrame(f.args);assert.deepEqual(f.calls,['setup','scene','v7-scene-mrt','postfx']);assert.equal(f.scenePass.updateBefore,f.original);assert.equal(f.renderer.toneMapping,7);assert.equal(f.renderer.xr.enabled,true);
});
test('retired generation during scene fence must never submit postFX',async()=>{
 const f=fixture();let live=true;f.args.check=()=>{if(!live)throw Error('retired')};f.args.drain=async()=>{live=false};await assert.rejects(stageV7OriginalFrame(f.args),/retired/);assert.ok(!f.calls.includes('postfx'));assert.equal(f.scenePass.updateBefore,f.original);
});
test('original graph missing or duplicating pass cannot become proof',async()=>{
 const f=fixture();f.args.renderPipeline.render=()=>{};await assert.rejects(stageV7OriginalFrame(f.args),/did not consume/);assert.equal(f.scenePass.updateBefore,f.original);
 const g=fixture();g.args.renderPipeline.render=()=>{g.scenePass.updateBefore({renderer:g.renderer});g.scenePass.updateBefore({renderer:g.renderer})};await assert.rejects(stageV7OriginalFrame(g.args),/repeated/);assert.equal(g.scenePass.updateBefore,g.original);
});

function shadowFixture(){
 const calls=[],viewports=[],atlas={width:4096,height:2048,setSize(w,h){calls.push('size');this.width=w;this.height=h},viewport:{set(...v){viewports.push(v)}}};
 const shadow={map:atlas,mapSize:{width:2048,height:2048},autoUpdate:true,needsUpdate:true,getViewportCount:()=>2,getFrameExtents:()=>({x:2,y:1}),getViewport:i=>({x:i,y:0,z:1,w:1}),getCamera:i=>i,updateMatrices(){calls.push('matrices')}};
 const renderer={autoClear:true,clear(){calls.push('clear')},render(s,c){assert.equal(this.autoClear,false);calls.push('draw-'+c)}};
 const scene={name:'world',updateMatrixWorld(){calls.push('world')}},camera={parent:null,updateMatrixWorld(){calls.push('camera')}};
 const node={shadow,shadowMap:atlas,light:{id:1},_atlasSize:{set(){}},renderShadow(){throw Error('unexpected original')},updateShadow(f){let saved=renderer.autoClear;try{this.renderShadow(f)}finally{renderer.autoClear=saved}}};
 const original=node.renderShadow;
 return {node,renderer,scene,camera,calls,viewports,original,check(){},drain:async label=>calls.push(label),emit(){}};
}
test('full atlas: original cascade order, clear once, fence each, restore original method',async()=>{
 const f=shadowFixture();await stageV7SunShadow(f);
 assert.deepEqual(f.calls,['world','camera','matrices','size','clear','draw-0','v7-shadow-cascade-0','draw-1','v7-shadow-cascade-1']);
 assert.deepEqual(f.viewports,[[0,0,2048,2048],[2048,0,2048,2048]]);
 assert.equal(f.node.renderShadow,f.original);assert.equal(f.scene.name,'world');assert.equal(f.renderer.autoClear,true);
});
test('shadow fence failure cannot submit second cascade',async()=>{
 const f=shadowFixture();f.drain=async()=>{throw Error('GPU lost')};
 await assert.rejects(stageV7SunShadow(f),/GPU lost/);
 assert.ok(!f.calls.includes('draw-1'));assert.equal(f.node.renderShadow,f.original);
});
test('scene and postFX never submit if shadow phase fails',async()=>{
 const f=fixture(),s=shadowFixture();f.args.sunShadowNode=s.node;f.args.scenePass.scene=s.scene;
 Object.assign(f.renderer,{clear(){},render(){throw Error('shadow failure')}});
 await assert.rejects(stageV7OriginalFrame(f.args),/shadow failure/);
 assert.ok(!f.calls.includes('scene')&&!f.calls.includes('postfx'));
 assert.equal(s.node.shadow.autoUpdate,true);assert.equal(s.node.shadow.needsUpdate,true);
});

function batchedShadowFixture(){
 const f=shadowFixture(),casters=Array.from({length:5},(_,id)=>({id,castShadow:true})),geom={},material={};
 let dispatch;
 const renders=[],clears=[];
 f.renderer.getRenderObjectFunction=()=>dispatch;
 f.renderer.setRenderObjectFunction=d=>dispatch=d;
 f.renderer.clear=()=>clears.push('clear');
 f.renderer.render=(scene,camera)=>{renders.push(camera);for(const obj of casters)dispatch(obj,scene,camera,geom,material,null,null,null,'opaque');};
 f.node.updateShadow=function(frame){
  const saved=dispatch,auto=f.renderer.autoClear;
  dispatch=(obj,scene,camera)=>f.calls.push('caster-'+camera+'-'+obj.id);
  try{this.renderShadow(frame)}finally{dispatch=saved;f.renderer.autoClear=auto;}
 };
 return {...f,casters,renders,clears,batchSize:2};
}
test('OMEGA shadow sub-batches cover exact original caster order and clear atlas once',async()=>{
 const f=batchedShadowFixture();await stageV7SunShadow(f);
 assert.deepEqual(f.calls.filter(x=>x.startsWith('caster')),Array.from({length:2},(_,i)=>Array.from({length:5},(_,j)=>'caster-'+i+'-'+j)).flat());
 assert.equal(f.clears.length,1);assert.equal(f.renders.length,6);
 assert.equal(f.calls.filter(x=>x.startsWith('v7-shadow-cascade')).length,6);
 assert.equal(f.node.renderShadow,f.original);
});
test('OMEGA shadow batch detects changed order instead of skipping or duplicating draws',async()=>{
 const f=batchedShadowFixture();f.drain=async()=>f.casters.reverse();
 await assert.rejects(stageV7SunShadow(f),/caster order changed/);
 assert.equal(f.node.renderShadow,f.original);
});
test('OMEGA failed fence prevents later shadow batches and cascades',async()=>{
 const f=batchedShadowFixture();f.drain=async()=>{throw Error('GPU loss')};
 await assert.rejects(stageV7SunShadow(f),/GPU loss/);
 assert.equal(f.renders.length,1);assert.equal(f.calls.filter(x=>x.startsWith('caster')).length,2);
});
