import test from 'node:test';
import assert from 'node:assert/strict';
import {splitTriangle,buildStaticPack,sourceTriangleLimit,auditStaticCellDensity} from '../../Tools/WorldCompiler/static-chunks.mjs';
import {createMaterialRegistry,verifyMaterialPack} from '../../Tools/WorldCompiler/material-protocol.mjs';
import {verifyAttributePack} from '../../Tools/WorldCompiler/geometry-attributes.mjs';
import {createHash} from 'node:crypto';
test('triangle clipping preserves negative-cell boundaries and vertical faces',()=>{
  const p=splitTriangle([[-16,0,-16],[80,0,-16],[32,0,80]]);
  assert.ok(p.length>3);
  const wall=splitTriangle([[64,0,0],[64,100,0],[64,0,80]]);
  assert.ok(wall.length>1 && wall.every(v=>v.x===1));
  assert.equal(splitTriangle([[0,0,0],[0,0,0],[0,0,1]]).length,0);
  assert.throws(()=>splitTriangle([[NaN,0,0],[1,0,0],[0,0,1]]));
});
test('deterministic cell-local records, original colors and category counts',()=>{
  const capture={triangles:[-16,0,-16,80,0,-16,32,0,80,0x987654,2, 1,0,1,1,100,1,1,0,10,0x123456,1]};
  const a=buildStaticPack(capture,{}),b=buildStaticPack(capture,{});
  assert.deepEqual(a.index,b.index);assert.ok(a.binary.equals(b.binary));
  assert.deepEqual(a.index.counts,{landmark:1,ground:1});
  for(let i=0;i<a.binary.length;i+=16){
    assert.ok(a.binary.readFloatLE(i)>=0&&a.binary.readFloatLE(i)<=64);
    assert.ok(a.binary.readFloatLE(i+8)>=0&&a.binary.readFloatLE(i+8)<=64);
    assert.ok([0x987654,0x123456].includes(a.binary.readFloatLE(i+12)));
  }
});

test('256m terrain cells preserve coarse local coordinates',()=>{
 const capture={triangles:[-16,0,-16,320,0,-16,128,0,320,0x987654,2, 257,0,257,257,100,257,257,0,280,0x123456,1]};
 const p=buildStaticPack(capture,{},256);
 assert.equal(p.index.cellMeters,256);
 assert.ok(p.index.chunks.length>4);
 for(let i=0;i<p.binary.length;i+=16){
   assert.ok(p.binary.readFloatLE(i)>=0&&p.binary.readFloatLE(i)<=256);
   assert.ok(p.binary.readFloatLE(i+8)>=0&&p.binary.readFloatLE(i+8)<=256);
 }
 assert.throws(()=>splitTriangle([[0,0,0],[1,0,0],[0,0,1]],128));
});

test('scenery measured fence expansion has scoped source headroom',()=>{
 assert.equal(sourceTriangleLimit('scenery'),1_500_000);
 assert.ok(1_362_491<=sourceTriangleLimit('scenery'));
 assert.equal(sourceTriangleLimit('terrain'),1_000_000);
 assert.equal(sourceTriangleLimit('static'),1_000_000);
 assert.equal(sourceTriangleLimit('street'),2_000_000);
 const oversize=[];oversize.length=(sourceTriangleLimit('scenery')+1)*11;
 assert.throws(()=>buildStaticPack({triangles:oversize},{},64,sourceTriangleLimit('scenery')),/invalid static capture/);
});

test('growing cell slabs preserve exact independently encoded geometry and sidecars',()=>{
 const registry=createMaterialRegistry(),rgb=0x123456;
 const ids=[registry.register({roughness:.4,metalness:0},rgb),registry.register({roughness:.8,metalness:0},rgb)];
 assert.notEqual(ids[0],ids[1]);
 const triangles=[],vertexAttributes=[],triangleMaterialIDs=[],triangleScopes=[];
 const expectedGeometry=Buffer.alloc(65*48),expectedMaterials=Buffer.alloc(65*2),expectedAttributes=Buffer.alloc(65*36);
 for(let i=0;i<65;i++){
   const y=i/8,coords=[1,y,1,2,y,1,1,y,2];
   triangles.push(...coords,rgb,i%2?1:2);
   triangleMaterialIDs.push(ids[i%2]);triangleScopes.push(i%2?'landmark':'ground');
   expectedMaterials.writeUInt16LE(ids[i%2],i*2);
   for(let j=0;j<3;j++){
     const uv=[i/16,j/4];vertexAttributes.push(0,1,0,...uv,3);
     const o=i*48+j*16;for(let k=0;k<3;k++)expectedGeometry.writeFloatLE(coords[j*3+k],o+k*4);
     expectedGeometry.writeFloatLE(rgb,o+12);
     const a=i*36+j*12;expectedAttributes.writeUInt32LE((0xc0000000|(511<<10))>>>0,a);
     expectedAttributes.writeFloatLE(uv[0],a+4);expectedAttributes.writeFloatLE(uv[1],a+8);
   }
 }
 const p=buildStaticPack({triangles,materials:registry.materials,triangleMaterialIDs,vertexAttributes,triangleScopes},{});
 assert.deepEqual(p.binary,expectedGeometry);assert.deepEqual(p.materialBinary,expectedMaterials);assert.deepEqual(p.attributeBinary,expectedAttributes);
 const c=p.index.chunks[0],sha=b=>createHash('sha256').update(b).digest('hex');
 assert.equal(p.index.chunks.length,1);assert.equal(c.count,65);
 assert.equal(c.sha256,sha(expectedGeometry));assert.equal(c.materialSHA256,sha(expectedMaterials));assert.equal(c.attributeSHA256,sha(expectedAttributes));
 assert.deepEqual(c.scopeRuns,triangleScopes.map(scope=>[scope,1]));
 verifyMaterialPack(p.index,p.binary,p.materialBinary);verifyAttributePack(p.index,p.attributeBinary);
});
test('cell limit rejects overflow during accumulation, never truncates',()=>{
 const triangles=[],n=Math.floor(1_048_576/48)+1;
 for(let i=0;i<n;i++)triangles.push(1,0,1,2,0,1,1,0,2,0x123456,i%2?1:2);
 assert.throws(()=>buildStaticPack({triangles},{}),/static cell too large 0,0/);
});

test('density audit counts exact fragments and minimum lossless pages without changing cap',()=>{
  const triangles=[],n=Math.floor(1_048_576/48)+1;
  for(let i=0;i<n;i++)triangles.push(1,0,1,2,0,1,1,0,2,0x123456,i%2?1:2);
  triangles.push(-2,0,-2,-1,0,-2,-2,0,-1,0x123456,1);
  triangles.push(0,0,0,0,0,0,0,0,0,0x123456,2);
  const result=auditStaticCellDensity({triangles});
  assert.equal(result.fragments,n+1);assert.equal(result.degenerate,1);assert.equal(result.cells,2);
  assert.equal(result.oversizedCells,1);assert.equal(result.minimumExtraPages,1);
  assert.deepEqual(result.top[0],{x:0,z:0,count:n,geometryBytes:n*48,minimumPages:2,decodedBytes:n*48});
  assert.throws(()=>buildStaticPack({triangles},{}),/static cell too large 0,0/);
  const small={triangles:[-16,0,-16,80,0,-16,32,0,80,0x987654,2,1,0,1,1,100,1,1,0,10,0x123456,1]};
  const audit=auditStaticCellDensity(small),pack=buildStaticPack(small,{});
  assert.equal(audit.fragments,pack.index.fragments);
  for(const cell of pack.index.chunks)assert.equal(audit.top.find(r=>r.x===cell.x&&r.z===cell.z).count,cell.count);
});

test('scenery two-page packing preserves exact record order and sidecar alignment',()=>{
 const registry=createMaterialRegistry(),rgb=0x123456;
 const id=registry.register({roughness:.4,metalness:0},rgb),triangles=[],triangleMaterialIDs=[],vertexAttributes=[];
 const limit=Math.floor(1048576/48),n=limit+2202;
 for(let i=0;i<n;i++){
   const y=i/32;triangles.push(1,y,1,2,y,1,1,y,2,rgb,i%2?1:2);
   triangleMaterialIDs.push(id);for(let j=0;j<3;j++)vertexAttributes.push(0,1,0,i/32,j/4,3);
 }
 const capture={triangles,triangleMaterialIDs,vertexAttributes,materials:registry.materials};
 const p=buildStaticPack(capture,{},64,1500000,false,2);
 assert.equal(p.index.fragments,n);assert.deepEqual(p.index.chunks.map(c=>[c.x,c.z,c.page,c.count,c.bytes]),[[0,0,0,limit,limit*48],[0,0,1,2202,2202*48]]);
 verifyMaterialPack(p.index,p.binary,p.materialBinary);verifyAttributePack(p.index,p.attributeBinary);
 for(let i=0;i<n;i++){
   assert.equal(p.binary.readFloatLE(i*48+4),i/32);
   assert.equal(p.materialBinary.readUInt16LE(i*2),id);
   assert.equal(p.attributeBinary.readFloatLE(i*36+4),i/32);
 }
 assert.throws(()=>buildStaticPack(capture,{}),/static cell too large/);
 const tooMany=[];for(let i=0;i<limit*2+1;i++)tooMany.push(1,0,1,2,0,1,1,0,2,rgb,i%2?1:2);
 assert.throws(()=>buildStaticPack({triangles:tooMany},{},64,1500000,false,2),/static cell too large/);
});
