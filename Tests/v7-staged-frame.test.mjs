import test from 'node:test';import assert from 'node:assert/strict';
import {stageV7OriginalFrame} from '../Runtime/v7-staged-frame.mjs';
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

test('cooperative first draw fences real batches before original postFX, then uses normal scene',async()=>{
 const f=fixture();
 f.scenePass._nycUpdateBeforeCooperative=async({renderer},checkpoint)=>{
   assert.equal(renderer.__nycCooperativeFrame,true);
   f.calls.push('batch-a');await checkpoint('scene-objects',1,'Palisades');
   f.calls.push('batch-b');await checkpoint('scene-objects',65,'Trees');
 };
 await stageV7OriginalFrame(f.args);
 assert.deepEqual(f.calls,['setup','batch-a','v7-scene-batch-scene-objects-1','batch-b','v7-scene-batch-scene-objects-65','v7-scene-mrt','postfx']);
 assert.equal(f.renderer.__nycCooperativeFrame,false);
 f.calls.length=0;await stageV7OriginalFrame(f.args);
 assert.deepEqual(f.calls,['setup','scene','v7-scene-mrt','postfx']);
});
test('cooperative fence failure retires frame before postFX and releases RAF hold',async()=>{
 const f=fixture();f.scenePass._nycUpdateBeforeCooperative=async(_,checkpoint)=>checkpoint('scene-objects',1,'Trees');
 f.args.drain=async()=>{throw Error('context lost')};
 await assert.rejects(stageV7OriginalFrame(f.args),/scene batch 1.*Trees.*context lost/);
 assert.equal(f.renderer.__nycCooperativeFrame,false);assert.ok(!f.calls.includes('postfx'));
 assert.equal(f.renderer.toneMapping,7);assert.equal(f.scenePass.updateBefore,f.original);
});
