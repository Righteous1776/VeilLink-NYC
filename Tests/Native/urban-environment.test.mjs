import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {injectUrbanTSL,injectUrbanBorough,buildLandUse,verifyLandUse,landUseBounds} from '../../Tools/WorldCompiler/urban-environment.mjs';
test('original environment factory capture anchors',async()=>{
 const tsl=injectUrbanTSL(await readFile('Engine/Scene/js/tsl-materials.js','utf8'));
 const borough=injectUrbanBorough(await readFile('Engine/Scene/js/boroughs.js','utf8'));
 for(const family of ['urban-water','park-lawn','road-surface','sidewalk','curb','park-paving','park-wall'])assert.ok(tsl.includes('family:"'+family+'"'));
 for(const family of ['borough-land','bulkhead'])assert.ok(borough.includes('family:"'+family+'"'));
});
test('preserves all four original land use channels and rejects corruption',()=>{
 const b=Buffer.alloc(landUseBounds.width*landUseBounds.height*4);
 b.set([1,2,3,4]);const p=buildLandUse({...landUseBounds,rgbaBase64:b.toString('base64')});
 assert.ok(b.equals(p.binary));assert.deepEqual(p.index.coverage,[1,1,1,1]);verifyLandUse(p.index,p.binary);
 p.binary[0]=0;assert.throws(()=>verifyLandUse(p.index,p.binary));
});

import {bakeIronFence} from '../../Tools/WorldCompiler/iron-fence.mjs';
test('source fence geometry preserves apertures, rails and original bounds',()=>{
 class Attribute{
  constructor(values,itemSize){this.values=values;this.itemSize=itemSize;this.count=values.length/itemSize;}
  getX(i){return this.values[i*this.itemSize];}
  getY(i){return this.values[i*this.itemSize+1];}
  getZ(i){return this.values[i*this.itemSize+2];}
 }
 class Geometry{
  constructor(){this.attributes={};}
  setAttribute(key,a){this.attributes[key]=a;return this;}
 }
 const THREE={BufferGeometry:Geometry,Float32BufferAttribute:Attribute};
 const g=new Geometry();
 // Source strip: 2.6 metres, one complete post repeat.
 const uv=[0,0,2.6,0,2.6,1,0,0,2.6,1,0,1];
 g.setAttribute('uv',new Attribute(uv,2));
 g.setAttribute('position',new Attribute(Array.from({length:6},(_,i)=>[uv[2*i],uv[2*i+1],0]).flat(),3));
 g.setAttribute('normal',new Attribute(Array.from({length:6},()=>[0,0,1]).flat(),3));
 const out=bakeIronFence(THREE,g),v=out.attributes.uv.values;
 assert.ok(v.length>12&&v.length%6===0);
 let area=0;
 for(let i=0;i<v.length;i+=6){
  const [ax,ay,bx,by,cx,cy]=v.slice(i,i+6);
  area+=Math.abs((bx-ax)*(cy-ay)-(by-ay)*(cx-ax))*.5;
  for(const [x,y] of [[ax,ay],[bx,by],[cx,cy]])assert.ok(x>=-1e-8&&x<=2.6+1e-8&&y>=-1e-8&&y<=1+1e-8);
  const u=(ax+bx+cx)/3,w=(ay+by+cy)/3;
  const pick=Math.abs(u/.13-Math.floor(u/.13)-.5)<=.1+1e-7&&w<=.985+1e-7;
  const post=Math.abs(u/2.6-Math.round(u/2.6))<=.017+1e-7;
  const rail=Math.abs(w-.9)<=.028+1e-7||Math.abs(w-.12)<=.022+1e-7;
  assert.ok(pick||post||rail,'triangle crosses source aperture');
 }
 // 20 nonoverlapping pickets (0.52m total), posts .0884m,
 // and rails 10% height. Post/first picket overlap is zero.
 assert.ok(Math.abs(area-(2.6*.10+(.52+.0884)*.885+.0884*.015))<1e-6);
 assert.throws(()=>bakeIronFence(THREE,new Geometry()),/source fence attributes/);
});
