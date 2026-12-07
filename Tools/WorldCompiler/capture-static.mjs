// Build-only original static geometry capture. No changes to original sources.
import {build} from 'esbuild';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {addGeometryAudit,injectManhattanAudit,injectBoroughAudit} from './landmark-audit.mjs';
import {createMaterialRegistry,injectTSLMaterialParameters,injectBoroughMaterialParameters} from './material-protocol.mjs';
import {createAttributeCapture,injectBoroughUV} from './geometry-attributes.mjs';
import {injectUrbanTSL,injectUrbanBorough} from './urban-environment.mjs';
import {sourceScope,injectManhattanRestoration,facadeInstanceParameters} from './landmark-restoration.mjs';
import {injectManhattanDetail} from './landmark-detail.mjs';
import {resolve,dirname} from 'node:path';
const root=resolve('Engine/Scene/js'), output=resolve('Build/V8Capture');
await mkdir(output,{recursive:true});
const original=resolve(root,'city-grid.js');
const anchor='  group.add(swInstanced, curbInstanced);';
let patched=0,landmarkPatched=0;
const broadway=JSON.parse(await readFile(resolve(output,'broadway-billboards.json'),'utf8'));
if(!Array.isArray(broadway)||!broadway.length||broadway.length>10000||broadway.some(b=>![b.x,b.y,b.z,b.w,b.h,b.rotY].every(Number.isFinite)||b.w<=0||b.h<=0||!Number.isInteger(b.variant)||b.variant<0||b.variant>5))throw Error('invalid source billboard placements');
await build({
  stdin:{resolveDir:root,sourcefile:'native-static-entry.js',contents:`
    import * as THREE from 'three/webgpu';
    import {buildCityGrid} from './city-grid.js';
    import {buildLandmarks} from './landmarks.js';
    import {createBillboardMaterial} from './tsl-materials.js';
    const addGeometryAudit = ${addGeometryAudit.toString()};
    const createMaterialRegistry = ${createMaterialRegistry.toString()};
    const createAttributeCapture = ${createAttributeCapture.toString()};
    const sourceScope = ${sourceScope.toString()};
    const facadeInstanceParameters = ${facadeInstanceParameters.toString()};
    globalThis.nycCaptureStatic=()=>{
      const scene=new THREE.Scene(), grid=buildCityGrid(scene), landmarks=buildLandmarks(scene);
      if(!grid.nativeStatic)throw Error('missing static capture hook');
      const matrices=new THREE.Matrix4(), world=new THREE.Matrix4(), p=new THREE.Vector3();
      const emittedScopes={},registry=createMaterialRegistry(),attributes=createAttributeCapture(THREE);
      const out=[],triangleScopes=[],landmarkCollision=landmarks.colliders.map(v=>({...v,minY:0})); const stats={landmarkMeshes:0,groundMeshes:0,landmarkTriangles:0,groundTriangles:0};
      function emit(obj,category,override){
        if(!obj.isMesh||!obj.visible)return;
        const g=obj.geometry, pos=g?.attributes?.position, idx=g?.index;
        if(!pos||pos.itemSize!==3||Array.isArray(obj.material))throw Error('unsupported original static mesh');
        const n=idx?idx.count:pos.count;
        if(n%3)throw Error('nontriangle mesh');
        // Material base colors are approximate when a TSL color node overrides
        // them; positions and transformations are extracted from the actual mesh.
        const rgb=override??(obj.material?.color?.getHex()??0xb0b6bb);
        const count=obj.isInstancedMesh?obj.count:1;
        stats[category+'Meshes']++;
        addGeometryAudit(emittedScopes,category,g,obj.material,count);
        for(let inst=0;inst<count;inst++){
          if(obj.isInstancedMesh){obj.getMatrixAt(inst,matrices);world.multiplyMatrices(obj.matrixWorld,matrices);}
          else world.copy(obj.matrixWorld);
          const materialID=registry.register(obj.material,rgb,facadeInstanceParameters(obj,inst,world));
          const scope=category==='ground'?'ground':sourceScope(obj,inst);
          // Upper structural parts are air-only; keep original ground footprints and open plazas.
          if(category==='landmark' && scope!=='times-square-broadway' && scope!=='unscoped' && !obj.material.transparent){
            g.computeBoundingBox();const b=g.boundingBox.clone().applyMatrix4(world),s=b.getSize(new THREE.Vector3());
            if(s.y>=2 && s.x>=.5 && s.z>=.5 && b.max.y>4 && Math.max(s.x,s.y,s.z)<=1000){
              landmarkCollision.push({minX:b.min.x,maxX:b.max.x,minY:Math.max(2,b.min.y),maxY:b.max.y,minZ:b.min.z,maxZ:b.max.z,scope});
            }
          }
          attributes.begin(world);
          for(let i=0;i<n;i+=3){
            for(let j=0;j<3;j++){
              const vertexIndex=idx?idx.getX(i+j):i+j;
              p.fromBufferAttribute(pos,vertexIndex).applyMatrix4(world);
              attributes.vertex(g,vertexIndex);
              out.push(p.x,p.y,p.z);
            }
            out.push(rgb,category==='landmark'?1:2);registry.triangleMaterialIDs.push(materialID);triangleScopes.push(scope);
            stats[category+'Triangles']++;
          }
        }
      }
      // Re-emit the original Broadway planes with the identical source
      // transform; the native spatial pack clips and batches them per cell.
      const signs=new THREE.Group();signs.userData.nativeLandmarkScope='times-square-broadway';
      for(const bb of ${JSON.stringify(broadway)}){
        const g=new THREE.PlaneGeometry(bb.w,bb.h);
        const o=new THREE.Mesh(g,createBillboardMaterial(bb.variant));
        o.position.set(bb.x,bb.y,bb.z);o.rotation.y=bb.rotY;signs.add(o);
        addGeometryAudit(landmarks.group.userData.nativeSourceAudit,'times-square-broadway',g,o.material,1);
      }
      scene.add(signs);
      scene.updateMatrixWorld(true);
      for(const item of grid.nativeStatic)item.object.traverse(obj=>emit(obj,'ground',item.rgb));
      landmarks.group.traverse(obj=>emit(obj,'landmark',null));
      signs.traverse(obj=>emit(obj,'landmark',null));
      if(stats.landmarkTriangles<1000||stats.groundTriangles<1000)throw Error('unexpectedly empty original static geometry');
      return {triangles:out,stats,landmarkCollision,sourceScopes:landmarks.group.userData.nativeSourceAudit,emittedScopes,materials:registry.materials,triangleMaterialIDs:registry.triangleMaterialIDs,vertexAttributes:attributes.values,triangleScopes};
    };
  `},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(output,'static.js'),
  plugins:[{name:'capture-original-ground',setup(b){
    b.onLoad({filter:/tsl-materials\.js$/},async args=>{
      if(resolve(args.path)!==resolve(root,'tsl-materials.js'))return;
      return {contents:injectUrbanTSL(injectTSLMaterialParameters(await readFile(args.path,'utf8'))),loader:'js',resolveDir:dirname(args.path)};
    });
    b.onLoad({filter:/landmarks\.js$/},async args=>{
      if(resolve(args.path)!==resolve(root,'landmarks.js'))return;
      landmarkPatched++;
      return {contents:injectManhattanRestoration(injectManhattanAudit(injectManhattanDetail(await readFile(args.path,'utf8')))),loader:'js',resolveDir:dirname(args.path)};
    });
    b.onLoad({filter:/city-grid\.js$/},async args=>{
    if(resolve(args.path)!==original)return;
    const source=await readFile(args.path,'utf8');
    if(source.split(anchor).length!==2)throw Error('ground capture anchor changed');
    patched++;
    return {contents:source.replace(anchor,anchor+`
      // Capture actual early grid geometry, excluding the 60km water plane.
      scene.add(group);
      return {nativeStatic:group.children.filter(m=>m!==harborWaterMesh).map(m=>({
        object:m,rgb:m.material===roadMat?0x45484d:m.material===sidewalkMat?0xa29e91:
          m.material===curbMat?0x777773:m.material===medianHedgeMat?0x48714a:undefined
      }))};
    `),loader:'js',resolveDir:dirname(args.path)};
  });}}]
});
if(patched!==1||landmarkPatched!==1)throw Error('static capture hook count');
const provenance={};
for(const name of ['city-grid.js','landmarks.js','city-config.js','nyc-geodata.js','tsl-materials.js','buildings.js']){
  provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
}
await writeFile(resolve(output,'static-provenance.json'),JSON.stringify(provenance)+'\n');
