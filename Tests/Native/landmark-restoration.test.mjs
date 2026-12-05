import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {injectManhattanRestoration,injectTerrainRestoration,facadeInstanceParameters,verifyLandmarkCoverage} from '../../Tools/WorldCompiler/landmark-restoration.mjs';
import {injectManhattanAudit,injectBoroughAudit} from '../../Tools/WorldCompiler/landmark-audit.mjs';
import {createMaterialRegistry} from '../../Tools/WorldCompiler/material-protocol.mjs';
import {buildStaticPack} from '../../Tools/WorldCompiler/static-chunks.mjs';
test('named mesh ownership survives facade re-emission and borough collection',async()=>{
 const a=injectManhattanRestoration(injectManhattanAudit(await readFile('Engine/Scene/js/landmarks.js','utf8')));
 assert.ok(a.includes('nativeInstanceScopes=boxes.map'));
 const b=injectTerrainRestoration(injectBoroughAudit(await readFile('Engine/Scene/js/boroughs.js','utf8')));
 assert.ok(b.includes('mesh.userData.nativeLandmarkScope=scope'));
});
test('box instance parameters are captured and retain distinct material identity',()=>{
 const a={getX:()=>20,getY:()=>40,getZ:()=>30,getW:()=>29.5};
 const material={userData:{nativeMaterial:{family:'prewar',baseRGB:0xdad0bc,parameters:{boxLocal:1}}}};
 const obj={material,isInstancedMesh:true,geometry:{attributes:{box:a}}};
 const world={elements:[20,0,0,0,0,40,0,0,0,0,30,0,100,60,200,1]};
 const p=facadeInstanceParameters(obj,0,world);
 assert.deepEqual(p,{boxX:100,boxY:60,boxZ:200,boxW:20,boxH:40,boxD:30,boxSeed:29.5});
 const registry=createMaterialRegistry();
 assert.notEqual(registry.register(material,0xffffff,p),registry.register(material,0xffffff,{...p,boxX:101}));
});
test('named fragment runs survive clipping and are verified against actual material and geometry bytes',()=>{
 const registry=createMaterialRegistry(),id=registry.register({},0x123456);
 const triangles=[-16,0,0,80,0,0,-16,0,16,0x123456,1,0,0,0,4,0,0,0,0,4,0x123456,2];
 const attrs=Array.from({length:6},()=>[0,1,0,0,0,3]).flat();
 const p=buildStaticPack({triangles,triangleScopes:['test-landmark','ground'],materials:registry.materials,triangleMaterialIDs:[id,id],vertexAttributes:attrs},{});
 const report=verifyLandmarkCoverage(p.index,p.binary,p.materialBinary,p.attributeBinary,'test');
 assert.equal(report['test-landmark'].min[0],-16);
 assert.equal(report['test-landmark'].max[0],80);
 assert.equal(report['test-landmark'].normalVertices,report['test-landmark'].fragments*3);
 p.index.chunks[0].scopeRuns[0][1]++;
 assert.throws(()=>verifyLandmarkCoverage(p.index,p.binary,p.materialBinary,p.attributeBinary,'test'));
});
