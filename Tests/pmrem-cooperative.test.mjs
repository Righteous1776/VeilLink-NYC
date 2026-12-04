import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {patchThreePMREM} from '../Scripts/patch-three-pmrem.mjs';
const read=p=>fs.readFileSync(p,'utf8');
test('cooperative PMREM adds async path, retains original GGX and mip algorithm', () => {
 const html=read('Build/City/index.html');
 assert.match(html,/async fromSceneCooperative/);
 assert.match(html,/async _applyPMREMCooperative/);
 assert.match(html,/await this\._renderCubeCooperative\(pmremTarget, lod, this\._ggxMaterial, checkpoint\)/);
 assert.match(html,/this\._renderCube\(pmremTarget, lod, this\._ggxMaterial\)/);
 assert.match(html,/var GGX_SAMPLES = 256/);
 assert.match(html,/var MIN_SIZE = 256/);
 const scripts=[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
 for(const s of scripts) new vm.Script(s[1]);
 assert.throws(()=>patchThreePMREM('wrong revision'),/anchor/);
});
test('cooperative startup restores sky and refuses lost contexts',()=>{
 const main=read('Engine/Scene/js/main.js'),light=read('Engine/Scene/js/lighting.js');
 assert.match(main,/gl\.fenceSync\(gl\.SYNC_GPU_COMMANDS_COMPLETE,0\)/);
 assert.match(main,/gl\.clientWaitSync\(fence,0,0\)/);
 assert.match(main,/finally \{ gl\.deleteSync\(fence\); \}/);
 assert.match(light,/finally \{\s*this\.sky\.showSunDisc\.value = 1;/);
 assert.match(main,/lighting-pmrem-complete/);
});
test('CI never passes normal gameplay smoke without scene-ready',()=>{
 assert.match(read('Scripts/verify-black-box-export.py'),/assert any\([^\n]*"scene-ready"[^\n]*normal game never reached scene-ready/);
});

test('native iOS platform policy reaches both backends without reducing quality',()=>{
 const p=read('Apps/NYC-iOS/NYCPlatformProfile.swift'),w=read('Apps/NYC-iOS/NYCWebView.swift'),m=read('Engine/Scene/js/main.js');
 assert.match(p,/targetEnvironment\(simulator\)/);
 assert.match(p,/MTLCreateSystemDefaultDevice\(\)/);
 assert.match(p,/"quality": "original"/);
 assert.match(w,/window\.__NYC_PLATFORM__ = Object.freeze/);
 assert.match(m,/isIOS26 && \(forceWebGL2 \|\| mobileScheduler\)/);
 assert.match(m,/pmrem-completed-unit/);
});
test('tile partition covers each mip exactly and restores target state on exception',async()=>{
 const html=read('Build/City/index.html');
 const start=html.indexOf('    async _updateCubeCooperative(');
 const end=html.indexOf('\n    }\n',start)+6;
 assert.ok(start>=0 && end>start);
 const method=new vm.Script('({'+html.slice(start,end)+'})').runInNewContext()._updateCubeCooperative;
 const vector=(x=0,y=0,w=256,h=256)=>({x,y,w,h,clone(){return vector(this.x,this.y,this.w,this.h)},set(x,y,w,h){Object.assign(this,{x,y,w,h})},copy(v){this.set(v.x,v.y,v.w,v.h)}});
 for(const lod of [0,1,2,3,4]){
  const sc=vector(),rt={width:256,scissor:sc,scissorTest:false,texture:{mipmapsAutoUpdate:true}};
  const draws=[],render={backend:{isWebGPUBackend:false},coordinateSystem:1,xr:{enabled:true},getRenderTarget:()=>null,getActiveCubeFace:()=>0,getActiveMipmapLevel:()=>0,setRenderTarget(t,f,l){this.face=f},render(){draws.push([this.face,sc.x,sc.y,sc.w>>lod,sc.h>>lod,rt.texture.mipmapsAutoUpdate])}};
  const camera={renderTarget:rt,activeMipmapLevel:lod,parent:{},coordinateSystem:1,children:Array(6).fill({})};
  const checkpoint=async()=>{};checkpoint.tileSize=64;
  await method.call({_renderer:render},camera,{},'capture',checkpoint);
  const edge=256>>lod;
  for(let f=0;f<6;f++){const pixels=new Set();for(const [face,x,y,w,h] of draws.filter(d=>d[0]===f))for(let j=y;j<y+h;j++)for(let i=x;i<x+w;i++){assert.ok(i<edge&&j<edge);const k=j*edge+i;assert.ok(!pixels.has(k));pixels.add(k)}assert.equal(pixels.size,edge*edge)}
  assert.equal(draws.filter(d=>d[5]).length,1);
  assert.equal(sc.w,256);assert.equal(rt.scissorTest,false);assert.equal(render.xr.enabled,true);
  const reject=async()=>{throw Error('injected')};reject.tileSize=64;
  await assert.rejects(method.call({_renderer:render},camera,{},'capture',reject),/injected/);
  assert.equal(sc.w,256);assert.equal(rt.scissorTest,false);assert.equal(render.xr.enabled,true);
 }
});
