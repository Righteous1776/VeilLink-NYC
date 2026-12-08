import assert from 'node:assert/strict';
import {adaptive,certificate,FaceIndex,sourceHeight,clip,area} from './v15-adaptive-surface.mjs';
const samples=fn=>Float64Array.from({length:4225},(_,i)=>fn(i%65,Math.floor(i/65)));
const planar=samples((x,z)=>12+x*.01-z*.02);
let mesh=adaptive(planar);
assert.equal(mesh.faces.length,1024);
assert.ok(mesh.maximumError<1e-10);
const spike=samples((x,z)=>x===32&&z===32?10:0);
mesh=adaptive(spike);
assert.ok(mesh.faces.length>1024&&mesh.faces.length<=8192);
const index=new FaceIndex(mesh.faces);
for(let z=0;z<=64;z+=.25){
    for(let x=0;x<=64;x+=.25){
        assert.ok(Math.abs(index.height(x,z)-sourceHeight(spike,x,z))<=.04000001);
    }
}
const rugged=samples((x,z)=>((x+z)%2)*.5);
mesh=adaptive(rugged);
assert.equal(mesh.faces.length,8192);
assert.equal(mesh.maximumError,0);
const curved=samples((x,z)=>Math.sin(x*.2)*Math.cos(z*.2));
mesh=adaptive(curved);
for(const f of mesh.faces)assert.ok(certificate(curved,f)<=.04000001);
const idx=new FaceIndex(mesh.faces),p=[[1.1,1.2],[52.7,9.2],[12.6,48.4]];
let total=0;
for(const id of idx.query(p))total+=area(clip(p,mesh.faces[id]));
assert.ok(Math.abs(total-area(p))<1e-6);
assert.throws(()=>adaptive(new Float64Array(4224)));
console.log('V15 conforming adaptive mesh continuous certificate and clipping PASS');
