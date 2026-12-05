import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {injectBoroughUV,verifyAttributePack,extendTriangle,writeVertexAttributes} from '../../Tools/WorldCompiler/geometry-attributes.mjs';
import {buildStaticPack,splitTriangle} from '../../Tools/WorldCompiler/static-chunks.mjs';
test('original borough UV hook exists; keeps source normal and UV attributes',async()=>{
 const original=await readFile('Engine/Scene/js/boroughs.js','utf8'),hooked=injectBoroughUV(original);
 assert.ok(hooked.includes("g.setAttribute('uv', new THREE.Float32BufferAttribute"));
});
test('clipped edges interpolate normals and UVs without modifying geometry bytes',()=>{
 const triangles=[-16,0,0,80,0,0,-16,0,16,0x123456,1,0,0,0,4,0,0,0,0,4,0x123456,2];
 const attr=[0,1,0,0,0,3,1,0,0,1,0,3,0,1,0,0,1,3,0,1,0,0,0,1,0,1,0,0,0,1,0,1,0,0,0,1];
 const extended=extendTriangle([[-16,0,0],[80,0,0],[-16,0,16]],attr,0);
 const pieces=splitTriangle(extended);
 const boundary=pieces.flatMap(x=>x.tri).find(v=>v[0]===64&&v[2]===0);
 assert.ok(boundary);assert.ok(Math.abs(boundary[6]-5/6)<1e-9);assert.ok(Math.abs(boundary[3]-5/6)<1e-9);
 const pack=buildStaticPack({triangles,vertexAttributes:attr},{});
 assert.ok(pack.binary.equals(buildStaticPack({triangles},{}).binary));
 const counts=verifyAttributePack(pack.index,pack.attributeBinary);
 assert.equal(counts.normals,counts.vertices);assert.ok(counts.uvs>0&&counts.uvs<counts.vertices);
 const corrupt=Buffer.from(pack.attributeBinary);corrupt[0]^=1;
 assert.throws(()=>verifyAttributePack(pack.index,corrupt));
 const b=Buffer.alloc(12);writeVertexAttributes(b,0,[0,0,0,-1,0,0,-2,3,1,1]);
 assert.equal(b.readUInt32LE(0)&1023,513);assert.equal(b.readFloatLE(4),-2);
});
