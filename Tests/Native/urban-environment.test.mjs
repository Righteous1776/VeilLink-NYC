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
