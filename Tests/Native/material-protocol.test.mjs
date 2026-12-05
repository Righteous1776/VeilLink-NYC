import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createMaterialRegistry,injectTSLMaterialParameters,injectBoroughMaterialParameters,verifyMaterialPack} from '../../Tools/WorldCompiler/material-protocol.mjs';
import {buildStaticPack} from '../../Tools/WorldCompiler/static-chunks.mjs';
test('source factories expose resolved authored parameter values',async()=>{
 const tsl=injectTSLMaterialParameters(await readFile('Engine/Scene/js/tsl-materials.js','utf8'));
 const borough=injectBoroughMaterialParameters(await readFile('Engine/Scene/js/boroughs.js','utf8'));
 for(const f of ['prewar','curtain-wall','chrysler-crown','billboard'])assert.ok(tsl.includes('family:"'+f+'"'));
 for(const f of ['landmark-weathered','emissive-trim','sign','bridge-lamp'])assert.ok(borough.includes('family:"'+f+'"'));
});
test('material identities survive clipping, dedup, stable order, RGB compatibility and corruption checks',()=>{
 const registry=createMaterialRegistry();
 const a={roughness:.7,metalness:0,userData:{nativeBaseSRGB:[.42,.62,.55],nativeMaterial:{family:'landmark-weathered',parameters:{flood:.45,courses:0,noise:.25}}}};
 const b={roughness:.9,metalness:0,userData:{nativeMaterial:{family:'landmark-weathered',parameters:{flood:.3,courses:.8,noise:.18}}}};
 const id=registry.register(a,0xffffff),other=registry.register(b,0xffffff);
 assert.equal(registry.register(a,0xffffff),id);assert.notEqual(id,other);
 const capture={triangles:[-16,0,-16,80,0,-16,32,0,80,0xffffff,1,1,0,1,1,100,1,1,0,10,0xffffff,2],materials:registry.materials,triangleMaterialIDs:[id,other]};
 const p=buildStaticPack(capture,{}),q=buildStaticPack(capture,{});
 assert.deepEqual(p.index,q.index);assert.ok(p.materialBinary.equals(q.materialBinary));
 assert.ok(p.binary.equals(buildStaticPack({triangles:capture.triangles},{}).binary));
 assert.equal(p.index.materialProtocol.materials[id].baseRGB,0x6b9e8c);
 verifyMaterialPack(p.index,p.binary,p.materialBinary);
 assert.equal(p.materialBinary.length,p.index.fragments*2);
 const corrupt=Buffer.from(p.materialBinary);corrupt[0]^=1;
 assert.throws(()=>verifyMaterialPack(p.index,p.binary,corrupt));
 assert.throws(()=>buildStaticPack({...capture,triangleMaterialIDs:[id,65535]},{}));
});
