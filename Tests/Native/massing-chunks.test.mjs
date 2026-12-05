import test from 'node:test';
import assert from 'node:assert/strict';
import {buildMassingPack,STRIDE} from '../../Tools/WorldCompiler/massing-chunks.mjs';
const geo={frame:{units:'m'},roads:[['road',10,'TW',2,0,[-8,-8,80,80]]]};
const box={x:64,y:20,z:64,w:20,h:40,d:20,ry:Math.PI/4,tone:0.4,mat:0,faces:[0,1,2,4],seed:18.25};
const buckets=[[box],[],[],[],[],[]];
test('rotated cross-cell box keeps one stable identity and identical bytes',()=>{
  const a=buildMassingPack(buckets,geo,{}),b=buildMassingPack(buckets,geo,{});
  assert.deepEqual(a.index,b.index);assert.ok(a.binary.equals(b.binary));
  const found=[];
  for(const c of a.index.chunks)for(let i=c.offset;i<c.offset+c.bytes;i+=STRIDE){
    if(a.binary.readUInt32LE(i)===0)found.push([c.x,c.z,a.binary.subarray(i,i+STRIDE)]);
  }
  assert.deepEqual(found.map(x=>x.slice(0,2)),[[0,0],[0,1],[1,0],[1,1]]);
  assert.ok(found.every(x=>x[2].equals(found[0][2])));
  assert.equal(a.index.sourceCount,2);assert.equal(a.index.counts.building,1);
  assert.equal(found[0][2].readFloatLE(12),20);
  assert.equal(found[0][2].readFloatLE(24),40);
  assert.equal(found[0][2].readUInt32LE(40),0|(1<<3)|(2<<6)|(4<<9));
  assert.equal(found[0][2].readFloatLE(44),18.25);
  assert.throws(()=>buildMassingPack([[{...box,faces:[0,1,2,5]}],[],[],[],[],[]],geo,{}));
  assert.throws(()=>buildMassingPack([[{...box,h:NaN}],[],[],[],[],[]],geo,{}));
});

test('unknown-width roads remain in geographic source and are explicitly counted',()=>{
  const a=buildMassingPack(buckets,{...geo,roads:[...geo.roads,['unknown',0,'TW',0,0,[1,1,4,4]]]},{});
  assert.equal(a.index.counts.unknownWidthRoadRecords,1);
  assert.equal(a.index.sourceCount,2);
});
