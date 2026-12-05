import test from 'node:test';
import assert from 'node:assert/strict';
import {buildFurniture} from '../../Tools/WorldCompiler/furniture-pack.mjs';
test('shared triangle, exact transforms, negative cell and original equivalent counts',()=>{
 const pose=(x)=>[1,0,0,0,0,1,0,0,0,0,1,0,x,0,0,1,0xfefdf1,0,0,0];
 const a=buildFurniture([{name:'fixture',vertices:[0,0,0,0,1,0,0,0,0,1,0,0],placements:[...pose(-1),...pose(130)],bounds:[0,0,0,1]}]);
 assert.equal(a.mesh.length,48);assert.equal(a.poses.length,160);
 assert.equal(a.index.instanceCount,2);assert.equal(a.index.expandedTriangles,2);
 assert.deepEqual(a.index.groups.map(g=>g.x),[-1,1]);
 assert.equal(a.poses.readFloatLE(48),-1);assert.equal(a.poses.readFloatLE(128),130);
 assert.equal(a.poses.readFloatLE(64),0xfefdf1);
});
