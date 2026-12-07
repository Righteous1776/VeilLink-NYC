import test from 'node:test';import assert from 'node:assert/strict';
import {buildLandmarkCollision,verifyLandmarkCollision} from '../../Tools/WorldCompiler/landmark-collision.mjs';
const row={minX:63,maxX:65,minY:0,maxY:120,minZ:-1,maxZ:1};
test('source solid indexed across negative and positive cell boundaries',()=>{
 const result=buildLandmarkCollision(Array.from({length:11},()=>({...row})),'manhattan');
 assert.equal(result.index.cells,4);assert.equal(result.index.memberships,44);
 assert.equal(verifyLandmarkCollision(result.binary,result.index,'manhattan').rows,11);
 assert.throws(()=>verifyLandmarkCollision(result.binary,{...result.index,sha256:'0'},'manhattan'));
 assert.throws(()=>buildLandmarkCollision(Array.from({length:11},()=>({...row,maxX:63})),'manhattan'));
});
