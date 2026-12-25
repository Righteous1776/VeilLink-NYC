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

test('native glass half-planes match original car layout and polygon margins',async()=>{
 const source=await readFile('Engine/Scene/js/actor-models.js','utf8');
 const shader=await readFile('Apps/NYC-iOS/NativeV8/NYCV8Actors.metal','utf8');
 const i=source.indexOf('const BODY_SPECS'),j=source.indexOf('// Section winding',i);
 const a=source.indexOf('function polygonPlanes'),b=source.indexOf('const coverage',a);
 assert.ok(i>=0&&j>i&&a>=0&&b>a);
 // Execute only the repository's pure source layout math; no browser,
 // Three.js, file IO, or network is needed by the extracted functions.
 const original=new Function(source.slice(i,j)+source.slice(a,b)+`
 return ['sedan','suv'].map(name=>{
 const spec=BODY_SPECS[name],L=carLayout(spec),cab=spec.cabin,bc=L.belt.cowl,bd=L.belt.deck,rf=L.rail.front,rm=L.rail.mid,rr=L.rail.rear;
 const side=[[cab.cowl,bc.y],[cab.roofFront,rf.y],[L.rail.roofMid,rm.y],[cab.roofRear,rr.y],[cab.deck,bd.y]];
 const front=[[-1,cab.cowl],[-1,cab.roofFront],[rf.x,cab.roofFront],[bc.x,cab.cowl]];
 const rear=[[-1,cab.roofRear],[-1,cab.deck],[bd.x,cab.deck],[rr.x,cab.roofRear]];
 return [polygonPlanes(side,[.05,.03,.03,.065,.02]),polygonPlanes(side,[.034,.016,.016,.05,.004]),polygonPlanes(front,[0,.045,.06,.05]),polygonPlanes(front,[0,.03,.045,.035]),polygonPlanes(rear,[0,.045,.065,.05]),polygonPlanes(rear,[0,.03,.05,.035])].flat();
 });`)();
 for(const [index,name] of ['sedan','utility'].entries()){
  const anchor='const float3 '+name+'[26]={';
  const start=shader.indexOf(anchor);assert.ok(start>=0);
  const end=shader.indexOf('};',start);assert.ok(end>start);
  const rows=[...shader.slice(start,end).matchAll(/float3\(([^)]+)\)/g)].map(m=>m[1].split(',').map(parseFloat));
  assert.equal(rows.length,26);
  for(let k=0;k<26;k++)for(let c=0;c<3;c++)assert.ok(Math.abs(rows[k][c]-original[index][k][c])<1e-7);
 }
});

test('original poster and rear plate factories expose all source canvas themes',async()=>{
 const tsl=await readFile('Engine/Scene/js/tsl-materials.js','utf8');
 const actors=await readFile('Engine/Scene/js/actor-models.js','utf8');
 const bake=await readFile('Tools/WorldCompiler/bake-source-artwork.py','utf8');
 const source=(s,a,b)=>{
   assert.equal(s.split(a).length,2);assert.equal(s.split(b).length,2);
   return s.slice(s.indexOf(a),s.indexOf(b,s.indexOf(a)));
 };
 let labels=[];
 const gradient={addColorStop(){}};
 const ctx=new Proxy({createLinearGradient:()=>gradient,createRadialGradient:()=>gradient,fillText(t){labels.push(t)}},
   {get(t,k){return k in t?t[k]:(()=>{})}});
 const document={createElement:()=>({width:0,height:0,getContext:()=>ctx})};
 const THREE={CanvasTexture:class{constructor(image){this.image=image}},SRGBColorSpace:'srgb'};
 const posterBody=source(tsl,'function createBillboardCanvasTexture(themeKey) {','function createBillboardMaterial(themeIndex = 0) {');
 const plateBody=source(actors,'function carPlateTexture() {','/**\n * Creates the TSL material for lofted vehicles.');
 const poster=new Function('THREE','document',posterBody+';return createBillboardCanvasTexture;')(THREE,document);
 const plate=new Function('THREE','document','let _carPlateTexture;'+plateBody+';return carPlateTexture;')(THREE,document);
 const signatures=new Set();
 for(let theme=0;theme<6;theme++){
   labels=[];const c=poster(theme).image;
   assert.equal(c.width,512);assert.equal(c.height,256);assert.ok(labels.length>=3);
   signatures.add(labels.join('|'));
 }
 assert.equal(signatures.size,6);
 labels=[];const p=plate().image;assert.equal(p.width,128);assert.equal(p.height,256);
 assert.deepEqual(labels,['4KM 728','7TR 319','2BJ 506','6XL 842']);
 assert.ok(bake.includes('levels(p,0,i*64,128,64)'));
 assert.ok(bake.includes('page.route("https://**/*"'));
 // Pixel-level checks belong to the Chromium bake and offline pack verifier.
});

import {DataUtils} from 'three';
import {buildWaterWaveMips,verifyWaterWaveMips} from '../../Tools/WorldCompiler/water-wave.mjs';
test('original deterministic FFT produces unit-energy LEAN moment mipmaps',async()=>{
 const source=await readFile('Engine/Scene/js/tsl-materials.js','utf8');
 const a=buildWaterWaveMips(source,DataUtils.toHalfFloat),b=buildWaterWaveMips(source,DataUtils.toHalfFloat);
 assert.equal(a.length,9);
 assert.equal(a.reduce((n,l)=>n+l.data.byteLength,0),699048);
 for(let i=0;i<a.length;i++)assert.deepEqual(a[i].data,b[i].data);
 const stats=verifyWaterWaveMips(a);
 assert.ok(Math.abs(stats.slopeMoment-1)<.005&&Math.abs(stats.heightRMS-1)<.005);
 a[8].data[2]=0;
 assert.throws(()=>verifyWaterWaveMips(a),/wave/);
 assert.throws(()=>buildWaterWaveMips(source.replace('function getWaterWaveTexture()','function removedWaveTexture()'),DataUtils.toHalfFloat),/getWaterWaveTexture/);
});

import {buildWaterReflection} from '../../Tools/WorldCompiler/water-reflection.mjs';
import * as reflectionGeo from '../../Engine/Scene/js/city-config.js';
test('source water reflection geography conserves slabs and paired shoreline controls',async()=>{
 const source=await readFile('Engine/Scene/js/tsl-materials.js','utf8');
 const g=buildWaterReflection(source,reflectionGeo);
 assert.equal(g.length,52);
 assert.deepEqual(g[0],[11,18,-7090,6512]);
 assert.deepEqual(g[4],[-2044,-7090,747,-5950]);
 assert.deepEqual(g[14],[-381,4310,999,5450]);
 assert.deepEqual(g[1],[-845.1,-5491.2,-13.6,-1397.5]);
 const shore=g.slice(20,38);
 assert.ok(shore.every((r,i)=>r[1]<r[2] && (!i||r[0]-shore[i-1][0]===900)));
 assert.ok(g.slice(15,20).concat(g.slice(38)).flat().every(x=>x===0));
 assert.deepEqual(buildWaterReflection(source,reflectionGeo),g);
 assert.throws(()=>buildWaterReflection(source.replace('  // A shoreline x(z)','  // changed anchor'),reflectionGeo),/anchor/);
});

import {bakeSteamCloud,validateSteamParticles} from '../../Tools/WorldCompiler/steam-source.mjs';
test('original steam cloud and authored particles conserve source data',async()=>{
 const source=await readFile('Engine/Scene/js/tsl-materials.js','utf8');
 const a=bakeSteamCloud(source),b=bakeSteamCloud(source);
 assert.equal(a.length,9);assert.equal(a.reduce((n,l)=>n+l.length,0),349524);
 for(let i=0;i<9;i++)assert.deepEqual(a[i],b[i]);
 assert.equal(a[0][3],0);
 assert.ok(a[0].some((v,i)=>i%4===3&&v>0));
 const st=await readFile('Engine/Scene/js/street-details.js','utf8');
 const locations=st.slice(st.indexOf('  const steamLocations = ['),st.indexOf('  const steamOrangeMat'));
 const arrays=st.slice(st.indexOf('  const puffsPerStack = 36;'),st.indexOf('  const orangeMatrices'));
 const loop=st.slice(st.indexOf('    for (let p = 0; p < puffsPerStack; p++) {'),st.indexOf('  addMatrixArrayInstanced(unitCyl, steamOrangeMat'));
 const rows=new Function('fromOldFrame','LANDMARK_SITES',locations+arrays+
  'for(let sIdx=0;sIdx<steamLocations.length;sIdx++){const {x:sx,z:sz,windX,windZ}=steamLocations[sIdx];'+loop+
  'return Array.from({length:totalSteamSprites},(_,i)=>[...smokeOriginArr.slice(i*3,i*3+3),0,...smokeWindArr.slice(i*3,i*3+3),0,...smokeParamsArr.slice(i*4,i*4+4)]);')(reflectionGeo.fromOldFrame,reflectionGeo.LANDMARK_SITES);
 assert.equal(validateSteamParticles(rows).length,504);
 rows[0][8]=.9;
 assert.throws(()=>validateSteamParticles(rows),/source steam particle/);
});

import {buildCanyonShafts,contactOpacity} from '../../Tools/WorldCompiler/source-light-effects.mjs';
test('original six canyon shaft locations and contact mask invariants',async()=>{
 const source=await readFile('Engine/Scene/js/street-details.js','utf8');
 const rows=buildCanyonShafts(source,reflectionGeo.fromOldFrame);
 assert.equal(rows.length,6);
 assert.deepEqual(rows.map(r=>r.slice(0,3)),[[0,42,640.5],[0,44,.3],[389,46,.3],[-310,42,-244.6],[-582,40,-85.4],[-155,48,-1290.1]]);
 assert.ok(rows.every(r=>r[4]===.12&&r[3]===0&&r[7]===0));
 assert.equal(contactOpacity(.5,.5),.88);
 assert.equal(contactOpacity(0,0),0);
 for(let y=0;y<=100;y++)for(let x=0;x<=100;x++){
   const u=x/100,v=y/100,a=contactOpacity(u,v);
   assert.ok(Number.isFinite(a)&&a>=0&&a<=.88);
   assert.ok(Math.abs(a-contactOpacity(1-u,v))<1e-12);
   assert.ok(Math.abs(a-contactOpacity(u,1-v))<1e-12);
 }
 assert.throws(()=>buildCanyonShafts(source.replace('  const canyonShafts = [','  const otherShafts = ['),reflectionGeo.fromOldFrame),/anchors/);
});
test('native light effects retain source plane dimensions and bounded inline uploads',async()=>{
 const contact=await readFile('Apps/NYC-iOS/NativeV8/NYCV13Contact.metal','utf8');
 const shaft=await readFile('Apps/NYC-iOS/NativeV8/NYCV13Steam.metal','utf8');
 const actors=await readFile('Apps/NYC-iOS/NativeV8/NYCV8Actors.swift','utf8');
 // V15 uses the original 18mm offset *above the rotated surface*, not
 // the old flat-pose plane. Retain the exact mask and assert slope coupling.
 assert.ok(contact.includes('v15TrafficSurfaceRotate(float3(local.x,0,local.y),size.zw)')&&
   contact.includes('pose.y+surface.y+.018f')&&contact.includes('chassis*.72f+core*.18f+wheel*.18f'));
 assert.ok(actors.includes('contactInstances.append(SIMD4(width,length,values[i+2].x,values[i+2].y))'));
 assert.ok(shaft.includes('float2(54,92)')&&shaft.includes('radial*rays*angle*sunActive*.065f'));
 assert.ok(actors.includes('contact(sedans,2.22,5.05)')&&actors.includes('contact(buses,2.92,12.1)'));
 // The old fourth loop was the legacy opaque traffic upload. Check the
 // three surviving two-vector inline paths individually so an omitted
 // contact, flare or signal cap cannot pass by counting unrelated loops.
 const bounded=[actors.slice(actors.indexOf('if showSignals {'),actors.indexOf('if firstPersonSedan && drive.ready',actors.indexOf('if showSignals {'))),
   actors.slice(actors.indexOf('func drawContactShadows('),actors.indexOf('func drawLampFlares(')),
   actors.slice(actors.indexOf('func drawLampFlares('),actors.indexOf('func drawCockpitGlazing('))];
 for(const path of bounded){
   assert.equal(path.split('by:256').length-1,1);
   assert.ok(path.includes('min(256,ptr.count-start)')&&path.includes('length:count*16,index:2')&&path.includes('instanceCount:count/2'));
 }
 for(const count of [1,127,128,129,257,504]){
  let sum=0;
  for(let start=0;start<count*2;start+=256){
   const n=Math.min(256,count*2-start);assert.ok(n*16<=4096&&n%2===0);sum+=n/2;
  }
  assert.equal(sum,count);
 }
});

import {sourceFlareParameters,nativeFlareWeight} from '../../Tools/WorldCompiler/source-light-effects.mjs';
test('native vehicle flare preserves original sedan taxi SUV lamp centres and source falloff',async()=>{
 const source=await readFile('Engine/Scene/js/actor-models.js','utf8');
 const traffic=await readFile('Engine/Scene/js/traffic.js','utf8');
 const shader=await readFile('Apps/NYC-iOS/NativeV8/NYCV13Contact.metal','utf8');
 const actors=await readFile('Apps/NYC-iOS/NativeV8/NYCV8Actors.swift','utf8');
 const rows=sourceFlareParameters(source);
 assert.deepEqual(rows.map(r=>r[0]),['sedan','taxi','suv']);
 const expected=[[.59,.69,2.55,.575,.795,-2.55],[.59,.69,2.55,.575,.795,-2.55],[.64,.86,2.60,.745,.985,-2.60]];
 for(let i=0;i<3;i++)for(let j=0;j<6;j++)assert.ok(Math.abs(rows[i][j+1]-expected[i][j])<1e-12);
 const lines=traffic.split('\n');
 const facing=lines.find(l=>l.includes('const flareFacing ='));
 const decay=lines.find(l=>l.includes('const k = (Math.min(1, (d - 40) / 80)'));
 const weight=lines.find(l=>l.includes('const w = k * (0.3 + 0.7 * flareFacing'));
 assert.ok(facing&&decay&&weight);
 const original=new Function('d','facing','front',facing+';const ease=()=>1,dip=1;'+decay+';'+weight+';return w;');
 for(let d=40;d<=400;d+=5)for(let a=-100;a<=100;a++){
   const f=a/100;
   assert.ok(Math.abs(nativeFlareWeight(d,f)-original(d,f,true))<1e-12);
   assert.ok(Math.abs(nativeFlareWeight(d,-f)-original(d,f,false))<1e-12);
 }
 assert.equal(nativeFlareWeight(39,1),0);
 assert.ok(shader.includes('float3(4.4f,4.1f,3.6f)')&&shader.includes('float3(3.4f,.16f,.1f)'));
 assert.ok(shader.includes('float lx=side*(front?(suv?.64f:.59f):(suv?.745f:.575f))'));
 assert.ok(actors.includes('vertexCount:24,instanceCount:count/2'));
 assert.ok(actors.includes('attachment.sourceRGBBlendFactor = .one;attachment.destinationRGBBlendFactor = .one'));
 assert.ok(!actors.includes('mode.z<0 && showSignals'));
});
