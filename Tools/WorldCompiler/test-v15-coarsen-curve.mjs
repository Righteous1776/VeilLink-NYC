import assert from 'node:assert/strict';
import {coarsen,Reference,topology,encode} from './v15-coarsen-curve.mjs';
import {parseAdaptive} from './v15_curve_road_projection.mjs';
function mesh(h){
    const faces=[];
    for(let z=0;z<64;z++)for(let x=0;x<64;x++){
        const a=[x,z,h(x,z)],b=[x+1,z,h(x+1,z)],c=[x,z+1,h(x,z+1)],d=[x+1,z+1,h(x+1,z+1)];
        faces.push([a,c,d],[a,d,b]);
    }
    return faces;
}
const plane=mesh((x,z)=>Math.fround(2+x/8+z/16)),p=coarsen(plane);
assert.ok(p.faces.length<plane.length/4);
assert.ok(p.maximumCertifiedDelta<1e-9);
assert.deepEqual(topology(plane).boundary,topology(p.faces).boundary);
const peak=mesh((x,z)=>x===32&&z===32?4:0),q=coarsen(peak);
assert.ok(q.faces.some(t=>t.some(p=>p[0]===32&&p[1]===32&&p[2]===4)));
assert.ok(q.maximumCertifiedDelta<=.010000001);
assert.deepEqual(topology(peak).boundary,topology(q.faces).boundary);
const encoded=encode(q.faces,0,0);
assert.equal(parseAdaptive(encoded.raw,{x:0,z:0,bytes:encoded.raw.length,vertices:encoded.vertices,triangles:encoded.triangles}).faces.length,q.faces.length);
assert.throws(()=>new Reference(plane.slice(1)));
assert.throws(()=>coarsen(plane,{tolerance:.5}));
console.log('V15 certified curve coarsening plane, peak, topology and binary PASS');
