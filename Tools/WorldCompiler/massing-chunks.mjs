import { createHash } from 'node:crypto';
export const CELL=64, STRIDE=48;
const sha=b=>createHash('sha256').update(b).digest('hex');
export function buildMassingPack(buckets,geo,provenance,{cell=CELL,buildingsOnly=false}={}){
  if(cell!==64&&cell!==256)throw Error('unsupported massing cell size');
  if(!Array.isArray(buckets)||buckets.length!==6||geo.frame?.units!=='m')throw Error('invalid capture/frame');
  const cells=new Map(), records=[],counts={building:0,road:0,unknownWidthRoadRecords:0};
  function add(b,kind){
    const {x,y,z,w,h,d,ry,tone,mat,faces,seed}=b;
    if(![x,y,z,w,h,d,ry,tone].every(Number.isFinite)||Math.max(Math.abs(x),Math.abs(z))>1e6||
        Math.abs(y)>10000||Math.min(w,h,d)<=0||Math.max(w,h,d)>10000||
        !Number.isInteger(mat)||mat<0||mat>6||tone<0||tone>1)throw Error('invalid original box');
    if(!Array.isArray(faces)||faces.length!==4||!faces.every(v=>Number.isInteger(v)&&v>=0&&v<=4)||
       !Number.isFinite(seed)||seed<0||seed>=1000)throw Error('invalid original facade metadata');
    // Index using the exact float32 representation that the runtime draws.
    const vals=[x,y,z,w,h,d,ry,tone].map(Math.fround);
    const [X,Y,Z,W,H,D,R]=vals;
    const ex=(Math.abs(Math.cos(R))*W+Math.abs(Math.sin(R))*D)/2;
    const ez=(Math.abs(Math.sin(R))*W+Math.abs(Math.cos(R))*D)/2;
    const id=records.length;
    if(id>=1_000_000)throw Error('instance ID limit');
    const rec=Buffer.alloc(STRIDE);
    rec.writeUInt32LE(id,0);rec.writeUInt32LE(mat,4);
    vals.forEach((v,i)=>rec.writeFloatLE(v,8+i*4));
    rec.writeUInt32LE(faces.reduce((acc,v,i)=>acc|(v<<(i*3)),0),40);
    rec.writeFloatLE(seed,44);
    records.push(rec);counts[kind]++;
    for(let cx=Math.floor((X-ex)/cell);cx<=Math.floor((X+ex)/cell);cx++)
      for(let cz=Math.floor((Z-ez)/cell);cz<=Math.floor((Z+ez)/cell);cz++){
        const key=cx+','+cz;
        if(!cells.has(key))cells.set(key,{x:cx,z:cz,ids:[]});
        cells.get(key).ids.push(id);
      }
  }
  buckets.forEach((items,mat)=>{
    if(!Array.isArray(items))throw Error('bad bucket');
    for(const b of items){if(b.mat!==mat)throw Error('material identity mismatch');add(b,'building');}
  });
  // Road centerline strips: real width and coordinates. Flat preview surfaces
  // are not the original bridge elevations, joints, lanes or terrain.
  for(const r of (buildingsOnly?[]:geo.roads)){
    const width=r[1],pts=r[5];
    if(!Number.isFinite(width)||width<0||!Array.isArray(pts)||pts.length%2)throw Error('invalid original road');
    // Source width 0 is unknown, not a zero-width physical road. Preserve its
    // centerline in the line pack; do not invent a width or silently drop it.
    if(width===0){counts.unknownWidthRoadRecords++;continue;}
    for(let i=0;i+3<pts.length;i+=2){
      const [x,z,X,Z]=pts.slice(i,i+4),len=Math.hypot(X-x,Z-z);
      if(!len)continue;
      add({x:(x+X)/2,y:0,z:(z+Z)/2,w:len,h:0.12,d:width,ry:-Math.atan2(Z-z,X-x),tone:0.5,mat:6,faces:[4,4,4,4],seed:0},'road');
    }
  }
  if(counts.building===0||(!buildingsOnly&&counts.road===0))throw Error('empty massing');
  const chunks=[],buffers=[];let offset=0,fragments=0;
  for(const c of [...cells.values()].sort((a,b)=>a.x-b.x||a.z-b.z)){
    const bytes=Buffer.concat(c.ids.map(id=>records[id]));
    if(bytes.length>1_048_576)throw Error('cell exceeds reader limit '+c.x+','+c.z);
    chunks.push({x:c.x,z:c.z,offset,bytes:bytes.length,count:c.ids.length,sha256:sha(bytes)});
    buffers.push(bytes);offset+=bytes.length;fragments+=c.ids.length;
  }
  const binary=Buffer.concat(buffers);
  const index={schema:'nyc-native-massing.v2',cellMeters:cell,recordBytes:STRIDE,sourceCount:records.length,
    fragments,bytes:binary.length,binarySHA256:sha(binary),frame:geo.frame,sourceProvenance:provenance,counts,chunks};
  return {binary,index};
}
