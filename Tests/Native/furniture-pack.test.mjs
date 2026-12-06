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
import {extractTowerGeometry,buildBuildingDetailTemplates} from '../../Tools/WorldCompiler/building-details.mjs';
test('original architecture templates preserve source placement, UV, shared geometry and stable fascia themes',async()=>{
 const source=await readFile('Engine/Scene/js/buildings.js','utf8');
 const tower=extractTowerGeometry(source);
 const base={x:11,y:30,z:-8,ry:Math.PI/2};
 const block={ry:Math.PI/2,cornices:[{...base,w:12,h:.9,d:8}],waterTowers:[base],
  hvacUnits:[{...base,w:4,h:3,d:5}],awnings:Array.from({length:5},(_,i)=>({...base,x:i*10+11,y:3.8,w:1.8,d:7,colorIdx:i})),
  scaffoldSheds:[{...base,y:.22,w:3.8,d:12}]};
 const r=buildBuildingDetailTemplates(THREE,mergeGeometries,[block],tower);
 assert.equal(r.templates.length,8);assert.equal(r.instances,16);
 assert.deepEqual(r.counts,{cornices:1,waterTowers:1,hvacUnits:1,awnings:5,scaffoldSheds:1});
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
 const packed=buildFurniture(r.templates);
 assert.equal(packed.index.instanceCount,16);
 assert.equal(packed.index.types.length,8);
 assert.equal(packed.poses.length,16*80);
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
