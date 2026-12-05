import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { GEO } from '../../Engine/Scene/js/nyc-geodata.js';
import { splitSegment, buildLinePack, STRIDE } from '../../Tools/WorldCompiler/line-chunks.mjs';
test('negative cells, corner crossing, exact boundary and zero length',()=>{
  const a=splitSegment(-96,-96,96,96);
  assert.deepEqual(a.map(v=>[v.cx,v.cz]),[[-2,-2],[-1,-1],[0,0],[1,1]]);
  assert.deepEqual(splitSegment(0,-64,0,64).map(v=>[v.cx,v.cz]),[[0,-1],[0,0]]);
  assert.equal(splitSegment(5,5,5,5).length,0);
  assert.throws(()=>splitSegment(NaN,0,1,1));
});
test('real original GEO compiles deterministically, chunk ranges and hashes are valid',()=>{
  const a=buildLinePack(GEO,'fixture'),b=buildLinePack(GEO,'fixture');
  assert.deepEqual(a.index,b.index);assert.ok(a.binary.equals(b.binary));
  assert.ok(a.index.counts.road>3000);assert.ok(a.index.counts.block>2000);
  assert.ok(a.index.counts.landmark>0);assert.ok(a.index.counts.coast>0);
  let offset=0,count=0;
  for(const c of a.index.chunks){
    assert.equal(c.offset,offset);assert.equal(c.bytes,c.count*STRIDE);
    const bytes=a.binary.subarray(offset,offset+c.bytes);
    assert.equal(createHash('sha256').update(bytes).digest('hex'),c.sha256);
    for(let i=0;i<bytes.length;i+=STRIDE){
      for(let j=0;j<4;j++){const v=bytes.readDoubleLE(i+16+j*8);assert.ok(v>=0&&v<=64);}
      assert.ok(bytes.readUInt32LE(i+4)<a.index.sourceCount);
    }
    offset+=c.bytes;count+=c.count;
  }
  assert.equal(offset,a.binary.length);assert.equal(count,a.index.fragments);
});
