import test from 'node:test';
import assert from 'node:assert/strict';
import {buildBoroughPack} from '../../Tools/WorldCompiler/borough-chunks.mjs';
test('original base height and tint survive spatial duplication',()=>{
 const b={x:256,y:3,z:256,w:20,h:80,d:20,rot:.5,tint:[.2,.4,.6],style:1,seed:4};
 const a=buildBoroughPack({list:[b],stats:{}},{}),c=buildBoroughPack({list:[b],stats:{}},{});
 assert.deepEqual(a.index,c.index);assert.ok(a.binary.equals(c.binary));
 assert.equal(a.index.chunks.length,4);assert.equal(a.index.sourceCount,1);
 for(const chunk of a.index.chunks){assert.equal(chunk.bytes,64);assert.equal(a.binary.readFloatLE(chunk.offset+4),3);assert.equal(a.binary.readFloatLE(chunk.offset+40),Math.fround(.2));}
 assert.throws(()=>buildBoroughPack({list:[{...b,tint:[2,0,0]}]},{}));
});
