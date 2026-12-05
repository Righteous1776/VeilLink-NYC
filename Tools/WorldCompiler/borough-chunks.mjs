import {createHash} from 'node:crypto';
export const CELL=256,STRIDE=64;
const sha=b=>createHash('sha256').update(b).digest('hex');
export function buildBoroughPack(capture,provenance){
 const {list,stats}=capture;
 if(!Array.isArray(list)||!list.length||list.length>1_000_000)throw Error('borough instance count');
 const cells=new Map(),records=[];
 for(const [id,b] of list.entries()){
  const {x,y,z,w,h,d,rot,tint,style,seed}=b;
  if(![x,y,z,w,h,d,rot,seed].every(Number.isFinite)||Math.max(Math.abs(x),Math.abs(z))>1e6||Math.abs(y)>10000||
     Math.min(w,h,d)<=0||Math.max(w,h,d)>10000||Math.abs(rot)>7||!Number.isInteger(style)||style<0||style>4||
     !Array.isArray(tint)||tint.length!==3||!tint.every(v=>Number.isFinite(v)&&v>=0&&v<=1)||seed<0||seed>=1000)throw Error('bad borough record '+id);
  const vals=[x,y,z,w,h,d,rot,seed,...tint].map(Math.fround);
  const [X,Y,Z,W,H,D,R,S,...T]=vals;
  const ex=(Math.abs(Math.cos(R))*W+Math.abs(Math.sin(R))*D)/2,ez=(Math.abs(Math.sin(R))*W+Math.abs(Math.cos(R))*D)/2;
  const buf=Buffer.alloc(STRIDE);
  // Original box has base at y, not center. Preserve original sRGB tint, seed and style.
  [X,Y,Z,style,W,H,D,R,id,S,...T,0,0,0].forEach((v,i)=>buf.writeFloatLE(v,i*4));
  records.push(buf);
  for(let cx=Math.floor((X-ex)/CELL);cx<=Math.floor((X+ex)/CELL);cx++)for(let cz=Math.floor((Z-ez)/CELL);cz<=Math.floor((Z+ez)/CELL);cz++){
   const key=cx+','+cz;if(!cells.has(key))cells.set(key,{x:cx,z:cz,ids:[]});
   cells.get(key).ids.push(id);
  }
 }
 const chunks=[],buffers=[];let offset=0,fragments=0;
 for(const c of [...cells.values()].sort((a,b)=>a.x-b.x||a.z-b.z)){
  const buf=Buffer.concat(c.ids.map(id=>records[id]));
  if(buf.length>1048576)throw Error('borough cell exceeds reader limit');
  chunks.push({x:c.x,z:c.z,offset,bytes:buf.length,count:c.ids.length,sha256:sha(buf)});
  buffers.push(buf);offset+=buf.length;fragments+=c.ids.length;
 }
 const binary=Buffer.concat(buffers);
 return {binary,index:{schema:'nyc-native-boroughs.v1',cellMeters:CELL,recordBytes:STRIDE,sourceCount:list.length,fragments,bytes:binary.length,binarySHA256:sha(binary),sourceProvenance:provenance,stats,chunks}};
}
