// V8 geographic line pack. No dependencies; no runtime network or JS requirement.
import { createHash } from 'node:crypto';
export const CELL = 64;
export const STRIDE = 48;
export const TYPES = Object.freeze({ road:1, block:2, landmark:3, coast:4 });
const sha = data => createHash('sha256').update(data).digest('hex');
const EPS = 1e-9;
function validPoint(x,z) {
  if (!Number.isFinite(x)||!Number.isFinite(z)||Math.abs(x)>1e6||Math.abs(z)>1e6)
    throw Error('invalid original coordinate');
}
// Split at grid lines, including negative coordinates and corner crossings.
// Assign an edge exactly on a boundary to the positive-side cell.
export function splitSegment(x0,z0,x1,z1) {
  validPoint(x0,z0); validPoint(x1,z1);
  const dx=x1-x0,dz=z1-z0;
  if(dx===0&&dz===0)return [];
  const ts=[0,1];
  for(const [a,b,delta] of [[x0,x1,dx],[z0,z1,dz]]) {
    if(!delta)continue;
    for(let k=Math.floor(Math.min(a,b)/CELL)+1;k*CELL<Math.max(a,b);k++){
      const t=(k*CELL-a)/delta;
      if(t>EPS&&t<1-EPS)ts.push(t);
    }
  }
  ts.sort((a,b)=>a-b);
  const out=[];
  for(let i=1,prev=ts[0];i<ts.length;i++){
    const t=ts[i];if(t-prev<=EPS)continue;
    const mid=(prev+t)/2;
    const cx=Math.floor((x0+dx*mid)/CELL),cz=Math.floor((z0+dz*mid)/CELL);
    const local=(v,k)=>{const q=v-k*CELL;if(q< -1e-6||q>CELL+1e-6)throw Error('clip outside cell');return Math.max(0,Math.min(CELL,q));};
    out.push({cx,cz,x0:local(x0+dx*prev,cx),z0:local(z0+dz*prev,cz),x1:local(x0+dx*t,cx),z1:local(z0+dz*t,cz)});
    prev=t;
  }
  return out;
}
export function buildLinePack(geo,sourceHash) {
  if(geo.version!==1||geo.frame?.units!=='m')throw Error('unsupported GEO schema/frame');
  const cells=new Map(),sources=[],counts={road:0,block:0,landmark:0,coast:0};
  let inputLength=0,outputLength=0,segments=0,fragments=0;
  function add(kind,name,flat,close=false) {
    if(!Array.isArray(flat)||flat.length<4||flat.length%2)throw Error('invalid polyline: '+name);
    const id=sources.length;
    sources.push({id,kind,name});
    for(let i=0;i<flat.length;i+=2)validPoint(flat[i],flat[i+1]);
    const n=flat.length/2;
    for(let i=0;i<(close?n:n-1);i++){
      const j=(i+1)%n;
      const x=flat[i*2],z=flat[i*2+1],X=flat[j*2],Z=flat[j*2+1];
      const len=Math.hypot(X-x,Z-z);if(!len)continue;
      inputLength+=len;segments++;counts[kind]++;
      for(const part of splitSegment(x,z,X,Z)){
        const key=part.cx+','+part.cz;
        if(!cells.has(key))cells.set(key,{cx:part.cx,cz:part.cz,records:[]});
        cells.get(key).records.push({type:TYPES[kind],source:id,segment:i,...part});
        outputLength+=Math.hypot(part.x1-part.x0,part.z1-part.z0);fragments++;
      }
    }
  }
  geo.roads.forEach((r,i)=>add('road',i+':'+r[0],r[5]));
  geo.blocks.forEach((b,i)=>add('block',String(i),b[0],true));
  for(const name of Object.keys(geo.landmarks).sort()){
    const ring=geo.landmarks[name].ring;
    if(Array.isArray(ring)&&ring.length>=6)add('landmark',name,ring,true);
  }
  for(const name of ['manhattan','upperManhattan'])add('coast',name,geo[name],true);
  for(const name of Object.keys(geo.boroughs).sort())geo.boroughs[name].forEach((ring,i)=>add('coast',name+':'+i,ring,true));
  if(Math.abs(inputLength-outputLength)>Math.max(1e-4,inputLength*1e-9))throw Error('segment coverage lost');
  const chunks=[],buffers=[];let offset=0;
  for(const cell of [...cells.values()].sort((a,b)=>a.cx-b.cx||a.cz-b.cz)){
    const buf=Buffer.alloc(cell.records.length*STRIDE);
    cell.records.forEach((r,i)=>{
      const o=i*STRIDE;buf.writeUInt32LE(r.type,o);buf.writeUInt32LE(r.source,o+4);buf.writeUInt32LE(r.segment,o+8);
      [r.x0,r.z0,r.x1,r.z1].forEach((v,j)=>buf.writeDoubleLE(v,o+16+j*8));
    });
    chunks.push({x:cell.cx,z:cell.cz,offset,bytes:buf.length,count:cell.records.length,sha256:sha(buf)});
    buffers.push(buf);offset+=buf.length;
  }
  const binary=Buffer.concat(buffers);
  const index={schema:'nyc-native-lines.v1',sourceSHA256:sourceHash,cellMeters:CELL,recordBytes:STRIDE,
    frame:geo.frame,types:TYPES,sourceCount:sources.length,segments,fragments,counts,bytes:binary.length,
    binarySHA256:sha(binary),chunks,sources};
  return {binary,index};
}
