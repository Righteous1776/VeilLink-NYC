import test from 'node:test';
import assert from 'node:assert/strict';
import {triangleHeight,candidateSites,probesFor,admit,chooseSites} from '../../Tools/WorldCompiler/surface-fixtures.mjs';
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
