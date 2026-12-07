import test from 'node:test';
import assert from 'node:assert/strict';
import {triangleHeight,candidateSites,candidateTiles,expandTile,probesFor,admit,chooseSites} from '../../Tools/WorldCompiler/surface-fixtures.mjs';
test('surface fixtures reject curb intrusion, missing support, conflicting and sloped ground',()=>{
 const c={id:'manhole',x:2,z:3,radius:.4};
 const p=probesFor(c);assert.equal(p.length,5);
 for(const x of p)x.surface={family:'road-surface',y:.04,conflict:false};
 assert.ok(Math.abs(admit(c,p).y-.044)<1e-8);
 p[1].surface.family='sidewalk';assert.equal(admit(c,p),null);
 p[1].surface.family='road-surface';p[1].surface.conflict=true;assert.equal(admit(c,p),null);
 p[1].surface.conflict=false;p[1].surface.y=.06;assert.equal(admit(c,p),null);
 p[1].surface=null;assert.equal(admit(c,p),null);
 assert.equal(triangleHeight(.5,.5,[[0,0,0],[2,0,0],[0,0,2]]),0);
 assert.equal(triangleHeight(3,3,[[0,0,0],[2,0,0],[0,0,2]]),null);
});
test('drains require road support plus an adjacent curb and deterministic separation',()=>{
 const c={id:'drain',x:0,z:0,radius:.25,edge:[1,0]};
 const p=probesFor(c);for(const x of p)x.surface={family:'road-surface',y:.02};
 assert.equal(admit(c,p),null);p[5].surface.family='curb';
 assert.ok(admit(c,p));p[5].surface.conflict=true;assert.equal(admit(c,p),null);
 assert.equal(chooseSites([c,{...c,x:5},{...c,x:20}]).length,2);
 assert.ok(candidateSites([{id:1,x:0,z:0,dx:1,dz:0,length:50}]).some(x=>x.id==='manhole'));
});

test('large dense city is processed by bounded tiles without truncating distant districts',()=>{
 const lanes=[];
 // 36,000 long parallel lane segments, vastly exceeding the old
 // 500,000 expanded-candidate limit without needing a global probe array.
 for(let z=0;z<300;z++)for(let x=0;x<120;x++)lanes.push({id:lanes.length,x:x*100,z:z*35,dx:1,dz:0,length:95});
 const tiles=candidateTiles(lanes);
 assert.ok(tiles.length>1000);
 let total=0,peak=0;
 for(const tile of tiles){
  const rows=expandTile(tile);total+=rows.length;peak=Math.max(peak,rows.length);
  assert.ok(rows.length<=320);
  assert.ok(rows.flatMap(probesFor).length<=1920);
 }
 assert.ok(total>500000);
 assert.ok(tiles.some(t=>t.manholes.some(p=>p.x>11000&&p.z>10000)));
 assert.equal(peak,Math.max(...tiles.map(t=>expandTile(t).length)));
 const small=lanes.slice(0,120);
 assert.deepEqual(candidateTiles(small),candidateTiles([...small].reverse()));
});
