// Build-only original static geometry capture. No changes to original sources.
import {build} from 'esbuild';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {addGeometryAudit,injectManhattanAudit,injectBoroughAudit} from './landmark-audit.mjs';
import {createMaterialRegistry,injectTSLMaterialParameters,injectBoroughMaterialParameters} from './material-protocol.mjs';
import {createAttributeCapture,injectBoroughUV} from './geometry-attributes.mjs';
import {injectUrbanTSL,injectUrbanBorough} from './urban-environment.mjs';
import {injectLandmarkSwatches,capturedLandmarkRGB} from './landmark-material-capture.mjs';
import {resolve,dirname} from 'node:path';
import {bakeIronFence} from './iron-fence.mjs';
import {injectBridgeContactIdentity,recordBridgeContact} from './bridge-contact-source.mjs';
const root=resolve('Engine/Scene/js'), output=resolve('Build/V8Capture');
await mkdir(output,{recursive:true});
const original=resolve(root,'city-grid.js');
const borough=resolve(root,'boroughs.js');
const start='  group.add(swInstanced, curbInstanced);';
const end='  if (benchMatrices.length) {';
let patched=0,bridgePatched=0;
await build({
  stdin:{resolveDir:root,sourcefile:'native-scenery-entry.js',contents:`
    import * as THREE from 'three/webgpu';
    import {buildCityGrid} from './city-grid.js';
    import {buildBoroughs} from './boroughs.js';
    const capturedLandmarkRGB = ${capturedLandmarkRGB.toString()};
    const addGeometryAudit = ${addGeometryAudit.toString()};
    const createMaterialRegistry = ${createMaterialRegistry.toString()};
    const createAttributeCapture = ${createAttributeCapture.toString()};
    const bakeIronFence = ${bakeIronFence.toString()};
    const recordBridgeContact = ${recordBridgeContact.toString()};
    globalThis.nycCaptureScenery=()=>{
      const scene=new THREE.Scene(), grid=buildCityGrid(scene), bridges=buildBoroughs(scene,{sidewalks:[]});
      if(!grid.nativeStatic||!bridges.nativeBridges)throw Error('missing static capture hook');
      const matrices=new THREE.Matrix4(), world=new THREE.Matrix4(), p=new THREE.Vector3();
      const emittedScopes={},registry=createMaterialRegistry(),attributes=createAttributeCapture(THREE);
      const out=[],bridgeContacts=[]; const stats={landmarkMeshes:0,groundMeshes:0,landmarkTriangles:0,groundTriangles:0,fenceSourceTriangles:0,fenceBakedTriangles:0};
      function emit(obj,category,override){
        if(!obj.isMesh||!obj.visible)return;
        const isFence=obj.material?.userData?.nativeIronFence===true;
        const g=isFence?bakeIronFence(THREE,obj.geometry):obj.geometry, pos=g?.attributes?.position, idx=g?.index;
        if(!pos||pos.itemSize!==3||Array.isArray(obj.material))throw Error('unsupported original static mesh');
        const n=idx?idx.count:pos.count;
        if(n%3)throw Error('nontriangle mesh');
        // Material base colors are approximate when a TSL color node overrides
        // them; positions and transformations are extracted from the actual mesh.
        const rgb=isFence?0x171a17:(override??capturedLandmarkRGB(obj.material));
        const material=isFence?new THREE.MeshStandardMaterial({color:0x171a17,metalness:.55,roughness:.5,side:THREE.DoubleSide}):obj.material;
        const materialID=registry.register(material,rgb);
        const count=obj.isInstancedMesh?obj.count:1;
        stats[category+'Meshes']++;
        if(isFence){
          stats.fenceSourceTriangles+=(obj.geometry.index?obj.geometry.index.count:obj.geometry.attributes.position.count)/3*count;
          stats.fenceBakedTriangles+=n/3*count;
        }
        addGeometryAudit(emittedScopes,category,g,material,count);
        for(let inst=0;inst<count;inst++){
          if(obj.isInstancedMesh){obj.getMatrixAt(inst,matrices);world.multiplyMatrices(obj.matrixWorld,matrices);}
          else world.copy(obj.matrixWorld);
          const contact=obj.userData?.nativeBridgeContacts?.[inst];
          if(contact){
            if(category!=='landmark'||!obj.isInstancedMesh||isFence)throw Error('unexpected bridge contact mesh');
            recordBridgeContact(bridgeContacts,contact,pos,idx,out.length/11);
          }
          attributes.begin(world);
          for(let i=0;i<n;i+=3){
            for(let j=0;j<3;j++){
              const vertexIndex=idx?idx.getX(i+j):i+j;
              p.fromBufferAttribute(pos,vertexIndex).applyMatrix4(world);
              attributes.vertex(g,vertexIndex);
              out.push(p.x,p.y,p.z);
            }
            out.push(rgb,category==='landmark'?1:2);registry.triangleMaterialIDs.push(materialID);
            stats[category+'Triangles']++;
          }
        }
      }
      scene.updateMatrixWorld(true);
      for(const item of grid.nativeStatic)item.object.traverse(obj=>emit(obj,'ground',item.rgb));
      for(const object of bridges.nativeBridges)object.traverse(obj=>emit(obj,'landmark',null));
      if(stats.landmarkTriangles<1000||stats.groundTriangles<1000)throw Error('unexpectedly empty original static geometry');
      if(!bridgeContacts.length||bridgeContacts.length>6000)throw Error('bridge contact source count');
      return {triangles:out,stats,bridgeContacts,sourceScopes:bridges.sourceScopes,emittedScopes,materials:registry.materials,triangleMaterialIDs:registry.triangleMaterialIDs,vertexAttributes:attributes.values};
    };
  `},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(output,'scenery.js'),
  plugins:[{name:'capture-scenery',setup(b){
    b.onLoad({filter:/tsl-materials\.js$/},async args=>{
      if(resolve(args.path)!==resolve(root,'tsl-materials.js'))return;
      let source=await readFile(args.path,'utf8');
      const anchor='  mat.alphaTest = 0.5;';
      const begin=source.indexOf('function createIronFenceMaterial()');
      const end=source.indexOf('\nfunction ',begin+1);
      if(begin<0||end<0||source.slice(begin,end).split(anchor).length!==2)throw Error('source fence material anchor');
      source=source.slice(0,begin)+source.slice(begin,end).replace(anchor,anchor+'\n  mat.userData.nativeIronFence=true;')+source.slice(end);
      return {contents:injectUrbanTSL(injectTSLMaterialParameters(source)),loader:'js',resolveDir:dirname(args.path)};
    });
    b.onLoad({filter:/city-grid\.js$/},async args=>{
      if(resolve(args.path)!==original)return;
      const source=await readFile(args.path,'utf8');
      if(source.split(start).length!==2||source.split(end).length!==2)throw Error('park capture anchor changed');
      patched++;
      return {contents:source.replace(start,start+'\n const nativeEarly=new Set(group.children);').replace(end,`
        scene.add(group);
        return {nativeStatic:group.children.filter(m=>!nativeEarly.has(m)).map(m=>({
          object:m,rgb:m.material===cpLawnMat?0x4b7042:m.material===cpMeadowMat?0x62894b:
            m.material===waterMat?0x355a70:m.material===cpDriveMat?0x55585a:
            m.material===cpPathMat?0x998d76:m.material===pavingMat?0xa49e91:undefined
        }))};
        `+end),loader:'js',resolveDir:dirname(args.path)};
    });
    b.onLoad({filter:/boroughs\.js$/},async args=>{
      if(resolve(args.path)!==borough)return;
      let raw=injectBridgeContactIdentity(await readFile(args.path,'utf8'));
      // Native visual detail only. Decorative bridge-edge trim follows the
      // authored deck curve, never changes its roadway/collision or routes.
      const detailAnchor='    // Deck lamps every 15 m along both parapets';
      if(raw.split(detailAnchor).length!==2)throw Error('V13 bridge detail anchor');
      raw=raw.replace(detailAnchor,`    // Low parapet strips and spaced decorative cap blocks, inside original deck edges.
    for(const s of [-W*.5+.12,W*.5-.12]){
      B.beam(steel,at(t0,s,y0+.24),at(t1,s,y1+.24),.16,.16);
      B.beam(steel,at(t0,s,y0+.63),at(t1,s,y1+.63),.10,.12);
      if(i%2===0)B.block(steel,at(t0,s,y0+.39),dir,.17,.55,.17);
    }
`+detailAnchor);
      const source=injectBoroughAudit(injectBoroughUV(injectBoroughMaterialParameters(injectLandmarkSwatches(raw))));
      const begin='  // Buildings (generic grid blocks + skyline signatures + island & landmark buildings) in chunked instanced meshes';
      const boundary='  // East River bridges, and the Roosevelt Island Tramway beside the Queensboro Bridge (before the island\'s trees,';
      const finish='  bridgeParts.build(group, { castShadow: true });';
      if(source.split(begin).length!==2||source.split(boundary).length!==2||source.split(finish).length!==2)throw Error('bridge capture anchor changed');
      const b0=source.indexOf(begin),b1=source.indexOf(boundary,b0);
      if(b1<b0)throw Error('bridge capture anchor order');
      bridgePatched++;
      let s=source.slice(0,b0)+'  const lm=createLandmarkMaterials();\n  const nativeEarlier=new Set(group.children);\n'+source.slice(b1);
      s=s.replace('  buildIslandTrees(group);','  // Trees are not part of the bridge pack.');
      s=s.replace(finish,finish+'\n  scene.add(group);\n  return {nativeBridges:group.children.filter(m=>!nativeEarlier.has(m)),sourceScopes:nativeSourceAudit};');
      return {contents:s,loader:'js',resolveDir:dirname(args.path)};
    });
  }}]
});
if(patched!==1||bridgePatched!==1)throw Error('scenery hook count');
const provenance={};
for(const name of ['city-grid.js','boroughs.js','city-config.js','nyc-geodata.js','tsl-materials.js']){
  provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
}
await writeFile(resolve(output,'scenery-provenance.json'),JSON.stringify(provenance)+'\n');
