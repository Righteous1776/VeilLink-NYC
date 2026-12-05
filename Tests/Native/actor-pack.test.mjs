import test from 'node:test';
import assert from 'node:assert/strict';
import {buildActorPack} from '../../Tools/WorldCompiler/actor-pack.mjs';
const v=[0,1,2,0,1,0,0,1,4];
const capture={mesh:[...v,...v,...v],curves:[],lanes:[{id:0,x:0,z:0,dx:0,dz:1,length:20,links:[]}]};
test('actor pack preserves positions, normal, UV, part ID and rejects dangling links',()=>{
 const a=buildActorPack(capture,{});assert.equal(a.binary.length,144);assert.equal(a.binary.readFloatLE(12),4);assert.equal(a.binary.readFloatLE(20),1);assert.equal(a.binary.readFloatLE(36),1);
 assert.throws(()=>buildActorPack({...capture,lanes:[{...capture.lanes[0],links:[1]}]},{}));
});
