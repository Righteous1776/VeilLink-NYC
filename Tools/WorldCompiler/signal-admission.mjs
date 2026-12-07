// Match the native C++ control contract in NYCTraffic.cpp, using its Float32 lane ABI.
// Only linked approaches with a perpendicular approach within 32m receive control.
const key=(x,z)=>Math.floor(x/32)+','+Math.floor(z/32);
export function buildSignalAdmission(lanes,curves){
 const linked=new Set(curves.map(c=>c.from)),cells=new Map(),controlled=new Map();
 function put(map,p){const k=key(p.x,p.z);if(!map.has(k))map.set(k,[]);map.get(k).push(p);}
 function nearby(map,x,z,range,fn){
  for(let i=Math.floor((x-range)/32);i<=Math.floor((x+range)/32);i++)
   for(let j=Math.floor((z-range)/32);j<=Math.floor((z+range)/32);j++)
    for(const p of map.get(i+','+j)??[])if(Math.hypot(p.x-x,p.z-z)<=range&&fn(p))return true;
  return false;
 }
 for(const i of linked){
  const l=lanes[i];if(!l)throw Error('signal lane index');
  const [x,z,dx,dz,length]=[l.x,l.z,l.dx,l.dz,l.length].map(Math.fround);
  if(![x,z,dx,dz,length].every(Number.isFinite)||length<=0)throw Error('signal lane value');
  put(cells,{x:x+dx*length,z:z+dz*length,axis:Math.abs(dx)>=Math.abs(dz)?0:1,dx,dz});
 }
 for(const ps of cells.values())for(const p of ps){
  if(nearby(cells,p.x,p.z,32,q=>q.axis!==p.axis))
   put(controlled,{...p,x:Math.fround(p.x),z:Math.fround(p.z)});
 }
 return (x,z)=>{
  if(!Number.isFinite(x)||!Number.isFinite(z))return false;
  x=Math.fround(x);z=Math.fround(z);
  // The Swift renderer excludes exactly diagonal samples.
  return nearby(controlled,x,z,30,p=>Math.abs(p.dx)>Math.abs(p.dz))
      && nearby(controlled,x,z,30,p=>Math.abs(p.dz)>Math.abs(p.dx));
 };
}
export const signalSiteKey=(x,z)=>Math.fround(x)+','+Math.fround(z);
