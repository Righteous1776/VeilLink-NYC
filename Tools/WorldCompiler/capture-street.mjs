import {build} from 'esbuild';
import {mkdir,readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve,dirname} from 'node:path';
import {extractTowerGeometry,extractEscapeGeometry,extractEscapeProxy,buildBuildingDetailTemplates} from './building-details.mjs';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture');
await mkdir(out,{recursive:true});
const hits={street:0,grid:0,paint:0};
const buildingBlocks=JSON.parse(await readFile(resolve(out,'building-details.json'),'utf8'));
const towerSource=extractTowerGeometry(await readFile(resolve(root,'buildings.js'),'utf8'));
const escapeText=await readFile(resolve(root,'fire-escapes.js'),'utf8');
const escapeSource=extractEscapeGeometry(escapeText),proxySource=extractEscapeProxy(escapeText);
await build({stdin:{resolveDir:root,sourcefile:'native-street-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {mergeGeometries} from 'three/addons/utils/BufferGeometryUtils.js';
const buildBuildingDetailTemplates = ${buildBuildingDetailTemplates.toString()};
import {buildCityGrid} from './city-grid.js';
import {buildLandmarks} from './landmarks.js';
import {buildStreetDetails} from './street-details.js';
import {buildRoadNetwork} from './road-network.js';
import {buildRoadPaint} from './road-paint.js';
globalThis.nycCaptureStreet=()=>{
 const scene=new THREE.Scene(),grid=buildCityGrid(scene),landmarks=buildLandmarks(scene);
 console.log('street: base grid and landmarks built');
 const street=buildStreetDetails(scene);
 console.log('street: original furniture built');
 const graph=buildRoadNetwork(grid.sidewalks,[...grid.footprints,...landmarks.colliders,...street.footprints]);
 console.log('street: road graph built');
 const paint=buildRoadPaint(scene,graph);
 console.log('street: road paint built');
 scene.updateMatrixWorld(true);
 const triangles=[],templates=[],stats={furnitureMeshes:0,furnitureInstances:0,furnitureTriangles:0,nonInstancedTriangles:0,nonInstancedMeshes:0,paintStrips:0,trees:street.nativeTrees.length};
 const matrix=new THREE.Matrix4(),world=new THREE.Matrix4(),pos=new THREE.Vector3();
 function emit(obj){
   if(!obj.isMesh||!obj.visible||obj.count===0||obj.material?.transparent||obj.geometry?.isInstancedBufferGeometry)return;
   const g=obj.geometry,p=g?.attributes?.position,idx=g?.index;
   if(!p||p.itemSize!==3||Array.isArray(obj.material))throw Error('unsupported street mesh');
   const n=idx?idx.count:p.count;if(n%3)throw Error('nontriangle street mesh');
   const count=obj.isInstancedMesh?obj.count:1;
   const rgb=obj.userData.nativeRGB??obj.material?.color?.getHex()??0x73777a;

   stats.furnitureMeshes++;stats.furnitureInstances+=count;
   if(obj.isInstancedMesh){
     const vertices=[],placements=[];
     g.computeBoundingSphere();
     const sphere=g.boundingSphere;
     if(!sphere||!Number.isFinite(sphere.radius))throw Error('invalid furniture bounds');
     for(let j=0;j<n;j++){pos.fromBufferAttribute(p,idx?idx.getX(j):j);vertices.push(pos.x,pos.y,pos.z,0);}
     for(let inst=0;inst<count;inst++){
       obj.getMatrixAt(inst,matrix);world.multiplyMatrices(obj.matrixWorld,matrix);
       const col=new THREE.Color(rgb);
       if(obj.instanceColor){const tint=new THREE.Color();obj.getColorAt(inst,tint);col.multiply(tint);}
       const junction=obj.userData.nativeSignalJunctions?.[inst];
       placements.push(...world.elements,col.getHex(),0,junction?.[0]??0,junction?.[1]??0);
     }
     templates.push({name:obj.name||g.type,vertices,placements,bounds:[sphere.center.x,sphere.center.y,sphere.center.z,sphere.radius]});
     stats.furnitureTriangles+=count*n/3;return;
   }
   stats.nonInstancedTriangles+=n/3;stats.nonInstancedMeshes++;
   if(triangles.length/11+n/3>2_000_000)throw Error('non-instanced street triangle budget');
   for(let inst=0;inst<count;inst++){
     if(obj.isInstancedMesh){obj.getMatrixAt(inst,matrix);world.multiplyMatrices(obj.matrixWorld,matrix);}
     else world.copy(obj.matrixWorld);
     for(let i=0;i<n;i+=3){
       for(let j=0;j<3;j++){pos.fromBufferAttribute(p,idx?idx.getX(i+j):i+j).applyMatrix4(world);triangles.push(pos.x,pos.y,pos.z);}
       triangles.push(rgb,1);stats.furnitureTriangles++;
     }
   }
 }
 street.group.traverse(emit);
 grid.nativeFurniture.forEach(emit);
 const architecture=buildBuildingDetailTemplates(THREE,mergeGeometries,${JSON.stringify(buildingBlocks)},${JSON.stringify(towerSource)},${JSON.stringify(escapeSource)},${JSON.stringify(proxySource)});
 stats.buildingDetails=architecture.counts;
 for(const t of architecture.templates){
   templates.push(t);
   const count=t.placements.length/20;
   stats.furnitureMeshes++;stats.furnitureInstances+=count;
   stats.furnitureTriangles+=count*t.vertices.length/12;
 }
 // Original paint strip parameters and dash phase captured from the actual generator.
 // Keep actual painted intervals instead of drawing entire dashed strips solid.
 const strips=paint.userData.nativePaint;
 for(const [ax,az,bx,bz,w,rgb,period,duty,phase,flow] of strips){
   const length=Math.hypot(bx-ax,bz-az),dx=(bx-ax)/length,dz=(bz-az)/length;
   if(![ax,az,bx,bz,w,rgb,period,duty,phase,flow].every(Number.isFinite)||period<=0||Math.abs(flow)<1e-8||duty<0||duty>1)throw Error('invalid original paint strip');
   if(length<.05)continue;
   const sx=-dz*w*.5,sz=dx*w*.5;
   function segment(start,end){
     if(end-start<.00001)return;
     const A=[ax+dx*start-sx,.075,az+dz*start-sz],B=[ax+dx*start+sx,.075,az+dz*start+sz];
     const C=[ax+dx*end+sx,.075,az+dz*end+sz],D=[ax+dx*end-sx,.075,az+dz*end-sz];
     if(triangles.length/11>=1_999_998)throw Error('street paint triangle budget exceeded');
     triangles.push(...A,...B,...C,rgb,2,...A,...C,...D,rgb,2);stats.paintStrips++;
   }
   if(duty>=1){segment(0,length);continue;}
   const min=Math.min(phase,phase+length*flow),max=Math.max(phase,phase+length*flow);
   for(let k=Math.floor(min/period)-1;k<=Math.ceil(max/period);k++){
     const a=(period*(k+(1-duty)*.5)-phase)/flow,b=(period*(k+(1+duty)*.5)-phase)/flow;
     segment(Math.max(0,Math.min(a,b)),Math.min(length,Math.max(a,b)));
   }
 }
 if(stats.paintStrips<1000||stats.furnitureInstances<100||stats.trees<100)throw Error('missing original street content');
 return {triangles,templates,stats,treeSites:street.nativeTrees,lamps:{...street.nativeLamps,stores:architecture.storeLights},steam:street.nativeSteam};
};
`},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(out,'street.js'),
plugins:[{name:'original-street-capture',setup(b){
 b.onLoad({filter:/(street-details|city-grid|road-paint)\.js$/},async args=>{
  const path=resolve(args.path);if(!path.startsWith(root+'/'))return;
  let src=await readFile(path,'utf8');
  function replace(a,b){if(src.split(a).length!==2)throw Error('capture anchor changed: '+a);src=src.replace(a,b);}
  if(path===resolve(root,'street-details.js')){
    hits.street++;
    replace('  AVENUES,\n  STREETS,','  AVENUES,\n  STREETS,\n  ALL_AVENUES,\n  ALL_STREETS,');
    replace('  const streetLensMatrices = [];','  const streetLensMatrices = [];\n  const aveJunctions=[],streetJunctions=[];');
    replace('  for (let a = 0; a < AVENUES.length; a++) {\n    const ave = AVENUES[a];\n    for (let s = 0; s < STREETS.length; s++) {\n      const st = STREETS[s];',`  const signalAvenues=ALL_AVENUES.filter(a=>!a.isHighway && a.segs?.length);
  const signalStreets=ALL_STREETS.filter(s=>s.runs?.length && !s.isTransverse);
  for (const base of signalAvenues) {
    for (const source of signalStreets) {
      const segment=base.segs.find(v=>source.z>=v.z0-0.1 && source.z<=v.z1+0.1 && v.w>0);
      const run=source.runs.find(v=>base.x>=v[0]-0.1 && base.x<=v[1]+0.1 && v[3]>0);
      if(!segment||!run)continue;
      const ave={...base,width:segment.w},st={...source,width:run[3]};`);
    replace('          (armDist < 4.0 ? aveLensMatrices : streetLensMatrices).push(dummy.matrix.clone());','          (armDist < 4.0 ? aveLensMatrices : streetLensMatrices).push(dummy.matrix.clone());\n          (armDist < 4.0 ? aveJunctions : streetJunctions).push([ave.x,st.z]);');
    replace('  const detailZMin = streetZ(61);\n  const detailZMax = streetZ(14);','  // Native coverage uses every validated non-park block, not a spawn-area crop.');
    replace('    if (b.cz < detailZMin || b.cz > detailZMax || b.cx < -920 || b.cx > 920) continue;','    // Keep original curb checks for all source blocks.');
    replace('  const placedPoles = [];','  const placedPoles = [];\n  const poleCells=new Map();\n  const poleKey=(x,z)=>Math.floor(x/16)+","+Math.floor(z/16);\n  const rememberPole=p=>{placedPoles.push(p);const k=poleKey(p.x,p.z);if(!poleCells.has(k))poleCells.set(k,[]);poleCells.get(k).push(p);};');
    replace('    for (let i = 0; i < placedPoles.length; i++) {\n      const dx = placedPoles[i].x - x;\n      const dz = placedPoles[i].z - z;\n      if (dx * dx + dz * dz < md2) return false;\n    }',`    const ix=Math.floor(x/16),iz=Math.floor(z/16),range=Math.ceil(minDist/16);
    for(let a=ix-range;a<=ix+range;a++)for(let b=iz-range;b<=iz+range;b++){
      for(const p of poleCells.get(a+","+b)??[]){
        const dx=p.x-x,dz=p.z-z;if(dx*dx+dz*dz<md2)return false;
      }
    }`);
    // Existing placements use exactly four push sites. Do not rewrite helper recursion.
    if((src.match(/placedPoles\.push\(\{ x:/g)??[]).length!==4)throw Error('pole placement anchors');
    src=src.replaceAll('placedPoles.push({ x:','rememberPole({ x:');

    // Native-only shared templates. Preserve instance locations, count and
    // original bounding envelopes so sidewalk clearance is not reduced.
    replace('new THREE.CylinderGeometry(0.22, 0.26, 0.85, 8), hydrantMat',`mergeGeometries([
      new THREE.CylinderGeometry(.145,.17,.56,20).translate(0,-.045,0),
      new THREE.CylinderGeometry(.24,.26,.10,20).translate(0,-.375,0),
      new THREE.CylinderGeometry(.22,.22,.065,20).translate(0,.235,0),
      new THREE.SphereGeometry(.22,20,10,0,Math.PI*2,0,Math.PI/2).scale(1,.72,1).translate(0,.267,0),
      new THREE.CylinderGeometry(.085,.085,.14,12).rotateZ(Math.PI/2).translate(.18,.015,0),
      new THREE.CylinderGeometry(.085,.085,.14,12).rotateZ(Math.PI/2).translate(-.18,.015,0),
      new THREE.CylinderGeometry(.065,.065,.045,6).translate(0,.402,0)
    ]), hydrantMat`);
    // Preserve the original instance matrices; label only the exact source
    // template so an optional native near-detail asset can replace it.
    replace('  group.add(hydrantInst);',`  hydrantInst.name='V14-Curb-Hydrant';group.add(hydrantInst);`);
    replace('new THREE.BoxGeometry(0.65, 1.25, 0.65), uspsMat',`mergeGeometries([
      new THREE.BoxGeometry(.61,.81,.61).translate(0,-.11,0),
      new THREE.CylinderGeometry(.305,.305,.61,24,1,false,0,Math.PI).rotateZ(Math.PI/2).translate(0,.295,0),
      new THREE.BoxGeometry(.65,.065,.65).translate(0,-.592,0),
      new THREE.BoxGeometry(.42,.055,.024).translate(0,.28,.317),
      new THREE.BoxGeometry(.44,.085,.020).translate(0,.19,.317),
      ...[-1,1].flatMap(x=>[-1,1].map(z=>new THREE.BoxGeometry(.09,.14,.09).translate(x*.23,-.52,z*.23)))
    ]), uspsMat`);
    replace('  addMatrixArrayInstanced(unitBox, cartSteelMat, cartBoxMatrices);',`  const nativeCartShell=mergeGeometries([
      new THREE.BoxGeometry(.98,.84,.98).translate(0,-.08,0),
      new THREE.BoxGeometry(1,.065,1).translate(0,.45,0),
      ...[-1,1].flatMap(x=>[-1,1].map(z=>new THREE.BoxGeometry(.045,.89,.045).translate(x*.477,0,z*.477))),
      ...[-.28,0,.28].map(z=>new THREE.BoxGeometry(.025,.12,.20).translate(.488,.30,z)),
      new THREE.BoxGeometry(.035,.045,.78).translate(-.482,.25,0)
    ]);
    addMatrixArrayInstanced(nativeCartShell, cartSteelMat, cartBoxMatrices);`);
    replace('  const treeField = createTreeField(scene, treePositions);','  scene.add(group); return {group,footprints,nativeTrees:treePositions,nativeSteam:Array.from({length:totalSteamSprites},(_,i)=>[...smokeOriginArr.slice(i*3,i*3+3),0,...smokeWindArr.slice(i*3,i*3+3),0,...smokeParamsArr.slice(i*4,i*4+4)]),nativeLamps:{cobra:cobraLampSites,point:[...streetPointSites,...(parkLampSites||[]).map(s=>({x:s.x,y:s.y,z:s.z,color:0xffe4b4,intensity:32,dist:14}))]}};\n  const treeField = createTreeField(scene, treePositions);');
    // Capture static signal housing and unlit lens color, not frozen live signals.
    replace('    group.add(inst);','    if(mat===aveSignalLensMat||mat===streetSignalLensMat||mat===walkSignalGlow)inst.userData.nativeRGB=0x14181e;\n    else if(mat===streetBladeMat)inst.userData.nativeRGB=0x0d6b3f;\n    else if(mat===lampBulbGlow)inst.userData.nativeRGB=0xfefdf1;\n    else if(mat===pedGlobeGlow){inst.userData.nativeRGB=0xfefdf2;inst.name='V14-Pedestrian-Globe';}
    if(geo===pedLampPostGeo)inst.name='V14-Pedestrian-Post';
    if(mat===aveSignalLensMat){inst.name='V14-Avenue-Signal-Lens';inst.userData.nativeSignalJunctions=aveJunctions;}
    if(mat===streetSignalLensMat){inst.name='V14-Street-Signal-Lens';inst.userData.nativeSignalJunctions=streetJunctions;}\n    group.add(inst);');
    replace('    group.add(shaft);','    // Volumetric shafts are not opaque geometry.');
    replace('  group.add(steamInstancedSprites);','  // Steam sprites require their original transparent animation.');
  }else if(path===resolve(root,'city-grid.js')){
    hits.grid++;
    replace('  if (benchMatrices.length) {','  const nativeFurniture=[];\n  if (benchMatrices.length) {');
    replace('    group.add(benchInst);','    group.add(benchInst);nativeFurniture.push(benchInst);');
    replace('    group.add(poleInst, globeInst);','    group.add(poleInst, globeInst);globeInst.userData.nativeRGB=0xfefdf3;nativeFurniture.push(poleInst,globeInst);');
    replace('return { group, sidewalks, footprints, highwayLanes, colliders };','return { group, sidewalks, footprints, highwayLanes, colliders, nativeFurniture };');
  }else if(path===resolve(root,'road-paint.js')){
    hits.paint++;
    replace('  const position = [];','  const nativePaint=[];\n  const position = [];');
    replace('    if (len < 0.05) return;','    if (len < 0.05) return;\n    nativePaint.push([ax,az,bx,bz,w,col.getHex(),period,duty,phase,flow]);');
    replace("  mesh.name = 'RoadMarkings';","  mesh.name = 'RoadMarkings';mesh.userData.nativePaint=nativePaint;");
  }
  return {contents:src,loader:'js',resolveDir:dirname(path)};
 });
}}]});
if(Object.values(hits).some(n=>n!==1))throw Error('street hook count '+JSON.stringify(hits));
const provenance={};
for(const name of ['street-details.js','city-grid.js','city-config.js','road-network.js','road-paint.js','trees.js','landmarks.js','tsl-materials.js','nyc-geodata.js','buildings.js','fire-escapes.js'])
 provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
await writeFile(resolve(out,'street-provenance.json'),JSON.stringify(provenance));
