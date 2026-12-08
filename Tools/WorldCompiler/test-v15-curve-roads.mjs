import assert from 'node:assert/strict';
import {CurveIndex,projectFragment} from './v15_curve_road_projection.mjs';
const f=new CurveIndex([[[0,0,10],[0,64,16.4],[64,64,29.2]],[[0,0,10],[64,64,29.2],[64,0,22.8]]]);
const tri=[[1,1,.1,0,0],[1,3,.1,0,1],[3,1,.1,1,0]];
const r=projectFragment(tri,f,0,0);
assert.ok(r.output.length>=1);assert.ok(Math.abs(r.projected-r.sourceArea)<1e-8);
for(const t of r.output)for(const v of t.vertices){
    const [x,y,z,u,w,h]=v;
    assert.ok(Math.abs(y-(10+.2*x+.1*z+.1))<1e-5);
    assert.ok(Math.abs(u-(x-1)/2)<1e-8&&Math.abs(w-(z-1)/2)<1e-8&&h===.1);
}
const curb=projectFragment(tri.map(v=>[v[0],v[1],.22,v[3],v[4]]),f,0,0);
assert.equal(curb.output.length,r.output.length);
for(let i=0;i<r.output.length;i++)for(let j=0;j<3;j++)assert.ok(Math.abs(curb.output[i].vertices[j][1]-r.output[i].vertices[j][1]-.12)<2e-6);
assert.throws(()=>projectFragment([[1,1,0,0,0],[1,1,0,0,0],[1,1,0,0,0]],f,0,0));
console.log('V15 curve road source area, grade, UV and hard relative height PASS');
