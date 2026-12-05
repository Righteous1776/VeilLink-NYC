import {createHash} from 'node:crypto';
const sha=b=>createHash('sha256').update(b).digest('hex');
export function buildActorPack(capture,provenance){
  const {mesh,lanes,curves}=capture;
  if(!Array.isArray(mesh)||mesh.length%27||mesh.length<27||mesh.length/9>200000)throw Error('invalid sedan geometry');
  const binary=Buffer.alloc(mesh.length/9*48);
  for(let i=0;i<mesh.length;i+=9){
    const v=mesh.slice(i,i+9);
    if(!v.every(Number.isFinite)||v.slice(0,3).some(x=>Math.abs(x)>10)||!Number.isInteger(v[8])||v[8]<0||v[8]>8)throw Error('invalid actor vertex');
    const o=i/9*48;
    [v[0],v[1],v[2],v[8],v[3],v[4],v[5],0,v[6],v[7],0,0].forEach((x,j)=>binary.writeFloatLE(x,o+j*4));
  }
  if(!Array.isArray(lanes)||lanes.length<1||lanes.length>100000)throw Error('invalid lane count');
  for(let i=0;i<lanes.length;i++){
    const l=lanes[i];
    if(l.id!==i||![l.x,l.z,l.dx,l.dz,l.length].every(Number.isFinite)||Math.abs(l.x)>1e6||Math.abs(l.z)>1e6||
      Math.abs(Math.hypot(l.dx,l.dz)-1)>1e-5||l.length<=0||l.length>10000||
      !Array.isArray(l.links)||l.links.some(k=>!Number.isInteger(k)||k<0||k>=lanes.length))throw Error('invalid lane '+i);
  }
  if(!Array.isArray(curves)||curves.length>200000)throw Error('invalid curve table');
  const expected=new Set(lanes.flatMap(l=>l.links.map(k=>l.id+','+k)));
  for(const c of curves){
    if(!expected.delete(c.from+','+c.to)||![c.x0,c.z0,c.x1,c.z1,c.x2,c.z2,c.x3,c.z3].every(Number.isFinite))throw Error('invalid curve');
    const a=lanes[c.from],b=lanes[c.to];
    if(Math.hypot(c.x0-a.x-a.dx*a.length,c.z0-a.z-a.dz*a.length)>.01||Math.hypot(c.x3-b.x,c.z3-b.z)>.01)throw Error('curve endpoint mismatch');
  }
  if(expected.size)throw Error('missing original connector');
  return {binary,index:{schema:'nyc-native-actors.v2',vertices:mesh.length/9,bytes:binary.length,sha256:sha(binary),lanes,curves,sourceProvenance:provenance}};
}
