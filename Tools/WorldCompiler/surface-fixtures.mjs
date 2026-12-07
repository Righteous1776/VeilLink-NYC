// Surface fixtures are decorative, not new navigation obstacles.
// All admitted support probes come from the actual compiled ground mesh.
import {readFile,open} from 'node:fs/promises';
import {resolve} from 'node:path';
const size=64, key=(x,z,cell=size)=>Math.floor(x/cell)+','+Math.floor(z/cell);
const families=new Set(['road-surface','sidewalk','curb','park-paving']);
export function triangleHeight(x,z,t){
 const [a,b,c]=t,ux=b[0]-a[0],uz=b[2]-a[2],vx=c[0]-a[0],vz=c[2]-a[2],det=ux*vz-uz*vx;
 if(Math.abs(det)<1e-9)return null;
 const dx=x-a[0],dz=z-a[2],u=(dx*vz-dz*vx)/det,v=(ux*dz-uz*dx)/det;
 if(u< -1e-6||v< -1e-6||u+v>1.000001)return null;
 const y=a[1]+u*(b[1]-a[1])+v*(c[1]-a[1]);
 return y>=-.1&&y<=.4?y:null;
}
// Keep a deterministic representative near each cell center rather
// than multiplying every lane segment by every curb offset. Process all
// occupied tiles; never truncate the city to a global candidate prefix.
export function candidateTiles(lanes){
 const anchors=new Map(),drains=new Map(),tiles=new Map();
 function select(map,cell,p){
  const cx=Math.floor(p.x/cell),cz=Math.floor(p.z/cell),k=cx+','+cz;
  const distance=(p.x-(cx+.5)*cell)**2+(p.z-(cz+.5)*cell)**2;
  const old=map.get(k);
  if(!old||distance<old.distance)map.set(k,{...p,distance});
 }
 for(const l of [...lanes].sort((a,b)=>a.id-b.id)){
  if(![l.x,l.z,l.dx,l.dz,l.length].every(Number.isFinite)||l.length<22||l.length>100000||Math.abs(Math.hypot(l.dx,l.dz)-1)>.02)continue;
  for(let s=11;s<=l.length-11;s+=28){
   const p={x:l.x+l.dx*s,z:l.z+l.dz*s,dx:l.dx,dz:l.dz};
   if(Math.abs(p.x)>100000||Math.abs(p.z)>100000)continue;
   select(anchors,32,p);select(drains,64,p);
  }
 }
 function add(p,drain){
  const k=key(p.x,p.z,256);
  if(!tiles.has(k))tiles.set(k,{manholes:[],drains:[]});
  tiles.get(k)[drain?'drains':'manholes'].push(p);
 }
 for(const p of anchors.values())add(p,false);
 for(const p of drains.values())add(p,true);
 return [...tiles.entries()].sort((a,b)=>a[0].localeCompare(b[0])).map(([key,tile])=>({key,...tile}));
}
export function expandTile(tile){
 const out=[];
 if(tile.manholes.length>64||tile.drains.length>16)throw Error('surface tile anchor invariant');
 for(const {x,z,dx,dz} of tile.manholes)out.push({id:'manhole',x,z,dx,dz,radius:.4});
 for(const {x,z,dx,dz} of tile.drains)for(const sign of [-1,1]){
  for(const offset of [2,3,4,5,6,7,8,9]){
   const qx=x-dz*sign*offset,qz=z+dx*sign*offset;
   out.push({id:'drain',x:qx,z:qz,dx,dz,radius:.25,edge:[qx-dz*sign,qz+dx*sign]});
  }
 }
 if(out.length>320)throw Error('surface tile candidate invariant');
 return out;
}
// Convenience for small tests only; production processes one tile at a time.
export function candidateSites(lanes){return candidateTiles(lanes).flatMap(expandTile);}
export function probesFor(c){
 const r=c.radius;
 return [[c.x,c.z],[c.x-r,c.z-r],[c.x-r,c.z+r],[c.x+r,c.z-r],[c.x+r,c.z+r],...(c.edge?[c.edge]:[])].map(([x,z])=>({x,z,surface:null}));
}
export function admit(c,probes){
 const body=probes.slice(0,5);
 if(body.some(p=>p.surface?.family!=='road-surface'||p.surface.conflict))return null;
 const heights=body.map(p=>p.surface.y),top=Math.max(...heights);
 if(top-Math.min(...heights)>.008)return null;
 if(c.id==='drain'&&(!['sidewalk','curb'].includes(probes[5]?.surface?.family)||probes[5].surface.conflict))return null;
 return {...c,y:top+.004};
}
export function chooseSites(candidates){
 const chosen=[],bins=new Map();
 for(const c of candidates){
  if(!c)continue;
  const spacing=c.id==='manhole'?14:18,ix=Math.floor(c.x/spacing),iz=Math.floor(c.z/spacing);
  let clear=true;
  for(let x=ix-1;x<=ix+1;x++)for(let z=iz-1;z<=iz+1;z++){
   for(const p of bins.get(c.id+'/'+x+','+z)??[])if(Math.hypot(p.x-c.x,p.z-c.z)<spacing)clear=false;
  }
  if(!clear)continue;
  const k=c.id+'/'+ix+','+iz; if(!bins.has(k))bins.set(k,[]);bins.get(k).push(c);chosen.push(c);
 }
 return chosen;
}
export async function buildSurfaceFixtures(root,lanes){
 const tiles=candidateTiles(lanes),packs=[],admitted=[];
 let candidateCount=0,peakTileCandidates=0,peakTileProbes=0;
 try{
  // Index the verified pack metadata once. Files stay open; each tile
  // reads only nearby cells. No global array of millions of probe objects.
  for(const stem of ['world-static','world-scenery','world-terrain']){
   const meta=JSON.parse(await readFile(resolve(root,stem+'.index.json'),'utf8')),cell=meta.cellMeters,materials=meta.materialProtocol.materials;
   if(meta.recordBytes!==48||![64,256].includes(cell))throw Error('surface pack ABI');
   const chunks=new Map();
   for(const chunk of meta.chunks){
    const k=chunk.x+','+chunk.z;
    if(!chunks.has(k))chunks.set(k,[]);chunks.get(k).push(chunk);
   }
   const geom=await open(resolve(root,stem+'.bin'),'r');
   let mats;try{mats=await open(resolve(root,stem+'.materials.bin'),'r');}catch(e){await geom.close();throw e;}
   packs.push({cell,materials,chunks,geom,mats});
  }
  for(const tile of tiles){
   const candidates=expandTile(tile),probeRows=candidates.map(probesFor),all=probeRows.flat();
   candidateCount+=candidates.length;peakTileCandidates=Math.max(peakTileCandidates,candidates.length);peakTileProbes=Math.max(peakTileProbes,all.length);
   for(const {cell,materials,chunks,geom,mats} of packs){
    const buckets=new Map();
    for(const p of all){const k=key(p.x,p.z,cell);if(!buckets.has(k))buckets.set(k,[]);buckets.get(k).push(p);}
    for(const [k,bucket] of buckets){
     const records=chunks.get(k);if(!records)continue;
     const sub=new Map();for(const p of bucket){const k=key(p.x,p.z,4);if(!sub.has(k))sub.set(k,[]);sub.get(k).push(p);}
     for(const chunk of records){
      const g=Buffer.alloc(chunk.bytes),m=Buffer.alloc(chunk.count*2);
      if((await geom.read(g,0,g.length,chunk.offset)).bytesRead!==g.length||(await mats.read(m,0,m.length,chunk.offset/48*2)).bytesRead!==m.length)throw Error('surface pack extent');
      const ox=chunk.x*cell,oz=chunk.z*cell;
      for(let i=0;i<chunk.count;i++){
       const family=materials[m.readUInt16LE(i*2)]?.family;
       if(!families.has(family))continue;
       const tri=[0,16,32].map(j=>[g.readFloatLE(i*48+j)+ox,g.readFloatLE(i*48+j+4),g.readFloatLE(i*48+j+8)+oz]);
       if(Math.min(...tri.map(p=>p[1]))>.4||Math.max(...tri.map(p=>p[1]))<-.1)continue;
       const x0=Math.min(...tri.map(p=>p[0])),x1=Math.max(...tri.map(p=>p[0])),z0=Math.min(...tri.map(p=>p[2])),z1=Math.max(...tri.map(p=>p[2]));
       function sample(rows){
        for(const p of rows){
         if(p.x<x0-1e-6||p.x>x1+1e-6||p.z<z0-1e-6||p.z>z1+1e-6)continue;
         const y=triangleHeight(p.x,p.z,tri);if(y===null)continue;
         if(!p.surface||y>p.surface.y+1e-5)p.surface={y,family,conflict:false};
         else if(Math.abs(y-p.surface.y)<=1e-5&&family!==p.surface.family)p.surface.conflict=true;
        }
       }
       const ax=Math.floor(x0/4),bx=Math.floor(x1/4),az=Math.floor(z0/4),bz=Math.floor(z1/4);
       if((bx-ax+1)*(bz-az+1)>sub.size){
        for(const rows of sub.values())sample(rows);
       }else for(let x=ax;x<=bx;x++)for(let z=az;z<=bz;z++){
        const rows=sub.get(x+','+z);if(rows)sample(rows);
       }
      }
     }
    }
   }
   for(let i=0;i<candidates.length;i++){const site=admit(candidates[i],probeRows[i]);if(site)admitted.push(site);}
  }
 }finally{for(const {geom,mats} of packs){await geom.close();await mats.close();}}
 const sites=chooseSites(admitted);
 // Flat, matching-size fallback mesh, no added collision. Close-detail
 // authored geometry is substituted only after native texture admission.
 const templates=[];
 for(const id of ['manhole','drain']){
  const points=sites.filter(s=>s.id===id),r=id==='manhole'?.4:.25;
  if(!points.length)continue;
  const vertices=[];
  if(id==='manhole')for(let i=0;i<16;i++){
   const a=i*Math.PI/8,b=(i+1)*Math.PI/8;vertices.push(0,0,0,0,r*Math.cos(b),0,r*Math.sin(b),0,r*Math.cos(a),0,r*Math.sin(a),0);
  }else vertices.push(-r,0,-r,0,-r,0,r,0,r,0,r,0,-r,0,-r,0,r,0,r,0,r,0,-r,0);
  const placements=points.flatMap(p=>[1,0,0,0,0,1,0,0,0,0,1,0,p.x,p.y,p.z,1,0x303236,0,0,0]);
  templates.push({name:id==='manhole'?'V14-Road-Manhole':'V14-Road-Drain',vertices,placements,bounds:[0,0,0,Math.SQRT2*r]});
 }
 return {templates,counts:{manholes:sites.filter(x=>x.id==='manhole').length,drains:sites.filter(x=>x.id==='drain').length,candidates:candidateCount,tiles:tiles.length,peakTileCandidates,peakTileProbes}};
}
