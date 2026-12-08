import assert from 'node:assert/strict';
import {Reference,gradient,coarsen,topology,GRADE_LIMIT,GRADE_HEIGHT_LIMIT} from './v15-coarsen-curve.mjs';
const mesh=h=>{
    const result=[];
    for(let z=0;z<64;z++)for(let x=0;x<64;x++){
        const a=[x,z,h(x,z)],b=[x+1,z,h(x+1,z)],c=[x,z+1,h(x,z+1)],d=[x+1,z+1,h(x+1,z+1)];
        result.push([a,c,d],[a,d,b]);
    }
    return result;
};
const p=mesh((x,z)=>2+x/8+z/16);
assert.deepEqual(gradient(p[0]),[.125,.0625]);
assert.deepEqual(gradient(p[1]),[.125,.0625]);
const q=coarsen(p,{tolerance:GRADE_HEIGHT_LIMIT,gradeLimit:GRADE_LIMIT});
assert.ok(q.faces.length<p.length/4&&q.maximumCertifiedGrade<1e-10);
assert.deepEqual(topology(q.faces).boundary,topology(p).boundary);
const h=mesh((x,z)=>Math.fround((x%2)*.0048+(z%2)*.0048));
const a=coarsen(h,{tolerance:.01}),b=coarsen(h,{tolerance:.005,gradeLimit:.003});
assert.ok(b.faces.length>=a.faces.length);
assert.ok(b.maximumCertifiedGrade<=.0030000001);
assert.ok(b.rejectedFans>0);
const ref=new Reference(h);
for(const f of b.faces){
    const c=ref.certify(f,.005,.003);
    assert.ok(c!==null);
}
const curved=mesh((x,z)=>Math.fround(.001*(x-32)**2+.0001*z*z));
const c=coarsen(curved,{tolerance:.005,gradeLimit:.008});
assert.ok(c.maximumCertifiedDelta<=.005000001&&c.maximumCertifiedGrade<=.0080000001);
assert.throws(()=>coarsen(p,{gradeLimit:.5}));
console.log('V15 dual height and directional-gradient merge constraints PASS');
