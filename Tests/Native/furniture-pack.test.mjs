import test from 'node:test';
import assert from 'node:assert/strict';
import {buildFurniture} from '../../Tools/WorldCompiler/furniture-pack.mjs';
test('shared triangle, exact transforms, negative cell and original equivalent counts',()=>{
 const pose=(x)=>[1,0,0,0,0,1,0,0,0,0,1,0,x,0,0,1,0xfefdf1,0,0,0];
 const a=buildFurniture([{name:'fixture',vertices:[0,0,0,0,1,0,0,0,0,1,0,0],placements:[...pose(-1),...pose(130)],bounds:[0,0,0,1]}]);
 assert.equal(a.mesh.length,48);assert.equal(a.poses.length,160);
 assert.equal(a.index.instanceCount,2);assert.equal(a.index.expandedTriangles,2);
 assert.deepEqual(a.index.groups.map(g=>g.x),[-1,1]);
 assert.equal(a.poses.readFloatLE(48),-1);assert.equal(a.poses.readFloatLE(128),130);
 assert.equal(a.poses.readFloatLE(64),0xfefdf1);
});

import {readFile} from 'node:fs/promises';
import * as THREE from 'three';
import {mergeGeometries} from 'three/addons/utils/BufferGeometryUtils.js';
import {extractTowerGeometry,extractEscapeGeometry,extractEscapeProxy,buildBuildingDetailTemplates} from '../../Tools/WorldCompiler/building-details.mjs';
test('original architecture templates preserve source placement, UV, shared geometry and stable fascia themes',async()=>{
 const source=await readFile('Engine/Scene/js/buildings.js','utf8');
 const tower=extractTowerGeometry(source);
 const escapeText=await readFile('Engine/Scene/js/fire-escapes.js','utf8');
 const escape=extractEscapeGeometry(escapeText),proxy=extractEscapeProxy(escapeText);
 const base={x:11,y:30,z:-8,ry:Math.PI/2};
 const block={ry:Math.PI/2,cornices:[{...base,w:12,h:.9,d:8}],waterTowers:[base],
  hvacUnits:[{...base,w:4,h:3,d:5}],awnings:Array.from({length:5},(_,i)=>({...base,x:i*10+11,y:3.8,w:1.8,d:7,colorIdx:i,sideDir:i%2?-1:1})),
  scaffoldSheds:[{...base,y:.22,w:3.8,d:12}],yards:[{x0:1,x1:5,z0:4,z1:9,ry:Math.PI/2}],fireEscapes:[{...base,y:3.6,landings:3,storey:3.5,h:8,facing:Math.PI}]};
 const r=buildBuildingDetailTemplates(THREE,mergeGeometries,[block],tower,escape,proxy);
 assert.equal(r.templates.length,13);assert.equal(r.instances,21);
 assert.deepEqual(r.counts,{cornices:1,waterTowers:1,hvacUnits:1,awnings:5,scaffoldSheds:1,yards:1,fireEscapes:1,escapeFloors:3});
 const t=name=>r.templates.find(v=>v.name==='Architecture-'+name);
 assert.equal(t('WaterTowerBarrel').placements[13],34.2);
 assert.equal(t('WaterTowerRoof').placements[13],36.7);
 assert.equal(t('WaterTowerTrestle').placements[13],31.3);
 assert.ok(Math.abs(t('Cornice').placements[13]-29.46)<1e-9);
 assert.ok(Math.abs(t('Cornice').placements[2]+12)<1e-9);
 assert.ok(t('WaterTowerTrestle').vertices.length>t('Cornice').vertices.length);
 assert.ok(t('WaterTowerBarrel').vertices.some((v,i)=>i%4===3&&v>0));
 assert.deepEqual(t('StoreFascia').placements.filter((_,i)=>i%20===17),[28,29,30,31,32]);
 assert.equal(t('StoreFascia').placements[13],4.68);
 const yard=t('Yard');assert.equal(yard.placements[12],3);assert.equal(yard.placements[13],.225);assert.equal(yard.placements[14],6.5);
 const parts=t=>new Set(t.vertices.filter((_,i)=>i%4===3).map(v=>Math.floor(v/2097152)));
 assert.deepEqual([...parts(t('Escape-0-1-1'))].sort(),[0,1,2,3,4]);
 assert.deepEqual([...parts(t('Escape-1-1-0'))].sort(),[0,1,2,3]);
 assert.deepEqual([...parts(t('Escape-0-0-0'))].sort(),[0,1]);
 assert.equal(t('Escape-1-1-0').placements[13],7.1);
 assert.equal(r.storeLights.length,5);assert.ok(r.storeLights.every(l=>l.store&&l.spot&&l.range===12&&Math.abs(Math.hypot(l.tx-l.x,l.tz-l.z)-1.4)<1e-9));
 const far=t('EscapeProxy');assert.equal(far.vertices.length/12,12);
 assert.deepEqual([...parts(far)].sort(),[1,3,4]);
 assert.ok(Math.abs(far.placements[13]-1.4)<1e-9);assert.equal(far.placements[5],10.2);
 assert.deepEqual(far.placements.slice(17,20),[35,3.5,8]);
 const packed=buildFurniture(r.templates);
 assert.equal(packed.index.instanceCount,21);
 assert.equal(packed.index.types.length,13);
 assert.equal(packed.poses.length,21*80);
 assert.throws(()=>extractTowerGeometry(source.replace('const barrelGeo =','const missingBarrel =')),/source tower template anchor/);
});
test('source storefront canvas uses five distinct authored themes and correct dimensions',async()=>{
 const source=await readFile('Engine/Scene/js/buildings.js','utf8');
 const get=(a,b)=>{assert.equal(source.split(a).length,2);assert.equal(source.split(b).length,2);return source.slice(source.indexOf(a),source.indexOf(b,source.indexOf(a)));};
 const themes=get('  const signThemes = [','  const MAX_SIGNS_PER_THEME');
 const draw=get("    const c = document.createElement('canvas');","    const tex = new THREE.CanvasTexture(c);");
 const labels=[];
 const ctx={fillRect(){},strokeRect(){},fillText(s){labels.push(s)}};
 const document={createElement:()=>({width:0,height:0,getContext:()=>ctx})};
 const factory=new Function('document',themes+';return signThemes.map(st=>{'+draw+';return c;});');
 const canvases=factory(document);
 assert.equal(canvases.length,5);
 assert.ok(canvases.every(c=>c.width===512&&c.height===96));
 assert.equal(new Set(labels).size,5);
});

test('architecture W lane preserves full 24-bit payload without relaxing XYZ limits',()=>{
 const fixture=()=>({name:'Architecture-Fixture',vertices:[0,0,0,0xffffff,1,0,0,1<<23,0,1,0,0],placements:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1,0x25292c,34,0,0],bounds:[0,0,0,1]});
 const a=buildFurniture([fixture()]);
 assert.equal(a.mesh.readFloatLE(12),0xffffff);
 assert.equal(a.mesh.readFloatLE(28),1<<23);
 for(const bad of [-1,0x1000000,.5,NaN,Infinity]){
  const t=fixture();t.vertices[3]=bad;assert.throws(()=>buildFurniture([t]),/architecture UV encoding/);
 }
 for(const bad of [-1000001,1000001,NaN,Infinity]){
  const t=fixture();t.vertices[0]=bad;assert.throws(()=>buildFurniture([t]),/furniture vertex/);
 }
 const ordinary=fixture();ordinary.name='ordinary';assert.throws(()=>buildFurniture([ordinary]),/furniture vertex/);
});

test('escape proxy height accepts integral floor counts despite decimal rounding',()=>{
 const proxy=(storey,floors)=>{const h=(floors-1)*storey+1;return {name:'Architecture-EscapeProxy',vertices:[0,0,0,2097152,1,0,0,6291456,0,1,0,8388608],placements:[1,0,0,0,0,h-1+storey/3.5*3.2,0,0,0,0,1,0,0,0,0,1,0x25292c,35,storey,h],bounds:[0,0,0,1]};};
 for(let j=280;j<=450;j++)for(let n=2;n<=7;n++){
  const packed=buildFurniture([proxy(j/100,n)]);
  assert.equal(packed.index.instanceCount,1);
 }
 for(const n of [1,2.1,7.01,8])assert.throws(()=>buildFurniture([proxy(3.2,n)]),/escape proxy dimensions/);
 const invalid=proxy(3.2,7);invalid.placements[5]+=0.01;assert.throws(()=>buildFurniture([invalid]),/escape proxy dimensions/);
});
