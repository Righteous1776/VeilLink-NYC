import {build} from 'esbuild';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash} from 'node:crypto';
import {addGeometryAudit,injectManhattanAudit,injectBoroughAudit} from './landmark-audit.mjs';
import {createMaterialRegistry,injectTSLMaterialParameters,injectBoroughMaterialParameters} from './material-protocol.mjs';
import {createAttributeCapture,injectBoroughUV} from './geometry-attributes.mjs';
import {injectUrbanTSL,injectUrbanBorough} from './urban-environment.mjs';
import {sourceScope,injectTerrainRestoration} from './landmark-restoration.mjs';
import {injectLibertyHD} from './liberty-hd.mjs';
import {injectLandmarkSwatches,capturedLandmarkRGB} from './landmark-material-capture.mjs';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture'),original=resolve(root,'boroughs.js');
await mkdir(out,{recursive:true});
const anchor='  const buildingMat = createBoroughBuildingMaterial();';
let patched=0;
await build({stdin:{resolveDir:root,sourcefile:'native-terrain-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {buildBoroughs} from './boroughs.js';
const capturedLandmarkRGB = ${capturedLandmarkRGB.toString()};
const addGeometryAudit = ${addGeometryAudit.toString()};
    const createMaterialRegistry = ${createMaterialRegistry.toString()};
    const createAttributeCapture = ${createAttributeCapture.toString()};
    const sourceScope = ${sourceScope.toString()};
globalThis.nycCaptureTerrain=()=>{
 const scene=new THREE.Scene(), group=buildBoroughs(scene).nativeTerrain;
 scene.updateMatrixWorld(true);
 const triangles=[],triangleScopes=[],p=new THREE.Vector3(),matrix=new THREE.Matrix4(),world=new THREE.Matrix4();
 const stats={ground:0,landmark:0,landmarkSwatches:{}},emittedScopes={},registry=createMaterialRegistry(),attributes=createAttributeCapture(THREE);
 group.traverse(obj=>{
   if(!obj.isMesh||!obj.visible)return;
   const pos=obj.geometry?.attributes?.position,idx=obj.geometry?.index;
   if(!pos||pos.itemSize!==3||Array.isArray(obj.material))throw Error('unsupported terrain mesh');
   const ground=['BoroughLand','BoroughBulkheads','Palisades'].includes(obj.name);
   const rgb=ground?(obj.name==='BoroughBulkheads'?0x77766e:0x687b59):capturedLandmarkRGB(obj.material);
   if(!ground && obj.material?.userData?.nativeBaseSRGB){
     const key=rgb.toString(16).padStart(6,'0');
     stats.landmarkSwatches[key]=(stats.landmarkSwatches[key]??0)+1;
   }
   const materialID=registry.register(obj.material,rgb,obj.name==='Palisades'?{ridge:1}:undefined);
   const scope=ground?'ground':sourceScope(obj);
   addGeometryAudit(emittedScopes,ground?'ground':'landmark',obj.geometry,obj.material,obj.isInstancedMesh?obj.count:1);
   const n=idx?idx.count:pos.count;
   if(n%3)throw Error('nontriangle terrain');
   for(let inst=0;inst<(obj.isInstancedMesh?obj.count:1);inst++){
     if(obj.isInstancedMesh){obj.getMatrixAt(inst,matrix);world.multiplyMatrices(obj.matrixWorld,matrix);}
     else world.copy(obj.matrixWorld);
     attributes.begin(world);
     for(let i=0;i<n;i+=3){
       for(let j=0;j<3;j++){
         const vertexIndex=idx?idx.getX(i+j):i+j;
         p.fromBufferAttribute(pos,vertexIndex).applyMatrix4(world);
         attributes.vertex(obj.geometry,vertexIndex);
         triangles.push(p.x,p.y,p.z);
       }
       triangles.push(rgb,ground?2:1);registry.triangleMaterialIDs.push(materialID);triangleScopes.push(scope);
       stats[ground?'ground':'landmark']++;
     }
   }
 });
 if(stats.ground<100||stats.landmark<100)throw Error('missing original terrain or landmarks');
 for(const key of ['6b9e8c','9e9482']){
   if(!stats.landmarkSwatches[key])throw Error('original copper/granite swatch missing: '+key);
 }
 return {triangles,stats,landmarkCollision:group.userData.nativeSolidParts,sourceScopes:group.userData.nativeSourceAudit,emittedScopes,materials:registry.materials,triangleMaterialIDs:registry.triangleMaterialIDs,vertexAttributes:attributes.values,triangleScopes,libertyEnhancement:group.userData.nativeLibertyEnhancement};
};
`},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(out,'terrain.js'),
plugins:[{name:'original-borough-list',setup(b){
    b.onLoad({filter:/tsl-materials\.js$/},async args=>{
      if(resolve(args.path)!==resolve(root,'tsl-materials.js'))return;
      return {contents:injectUrbanTSL(injectTSLMaterialParameters(await readFile(args.path,'utf8'))),loader:'js',resolveDir:dirname(args.path)};
    });
    b.onLoad({filter:/boroughs\.js$/},async args=>{
 if(resolve(args.path)!==original)return;
 let source=injectLibertyHD(injectTerrainRestoration(injectBoroughAudit(injectBoroughUV(injectBoroughMaterialParameters(injectLandmarkSwatches(injectUrbanBorough(await readFile(args.path,'utf8'))))))));
 const collisionAnchor='    if (matrix) g.applyMatrix4(matrix);';
 if(source.split(collisionAnchor).length!==2)throw Error('outer collision part anchor');
 source=source.replace('function createPartCollector() {','const nativeSolidParts=[];\nfunction createPartCollector() {');
 source=source.replace(collisionAnchor,collisionAnchor+`
    // Keep individual source solid pieces before the render material merge.
    if(['statue-of-liberty','ellis-island','governors-island','ravenswood','newtown-creek','domino-sugar','yankee-stadium','hoboken-terminal'].includes(nativeAuditScope)){
      g.computeBoundingBox();const b=g.boundingBox;
      if(b){const s=b.getSize(new THREE.Vector3());
        if(s.x>.15 && s.y>.15 && s.z>.15 && s.x<=1000 && s.y<=1000 && s.z<=1000){
          nativeSolidParts.push({minX:b.min.x,maxX:b.max.x,minY:b.min.y,maxY:b.max.y,minZ:b.min.z,maxZ:b.max.z,scope:nativeAuditScope});
        }
      }
    }`);
 if(source.split(anchor).length!==2)throw Error('borough capture anchor changed');
 patched++;
 return {contents:source.replace(anchor,'  parts.build(group); group.userData.nativeSourceAudit=nativeSourceAudit; group.userData.nativeSolidParts=nativeSolidParts; group.userData.nativeLibertyEnhancement=nativeLibertyEnhancement; scene.add(group); return {nativeTerrain:group};\n'+anchor),loader:'js',resolveDir:dirname(args.path)};
});}}]});
if(patched!==1)throw Error('borough hook count');
const provenance={};
for(const name of ['boroughs.js','city-config.js','nyc-geodata.js','tsl-materials.js'])provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
await writeFile(resolve(out,'terrain-provenance.json'),JSON.stringify(provenance));
