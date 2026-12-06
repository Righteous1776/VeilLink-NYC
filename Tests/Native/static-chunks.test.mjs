import test from 'node:test';
import assert from 'node:assert/strict';
import {splitTriangle,buildStaticPack,sourceTriangleLimit} from '../../Tools/WorldCompiler/static-chunks.mjs';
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
