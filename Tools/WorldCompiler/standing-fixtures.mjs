// Derive an offline street supplement from an already verified world.
// No new road/sidewalk geometry, no remote assets, no surveyed-site claim.
// Render and collision share exactly the same Float32 site coordinates.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {triangleHeight} from './surface-fixtures.mjs';
const root=resolve(process.argv[2]||'Build/NativeWorld');
const digest=b=>createHash('sha256').update(b).digest('hex');
const json=async n=>JSON.parse(await readFile(resolve(root,n),'utf8'));
const read=async n=>readFile(resolve(root,n));
const write=async(n,b)=>writeFile(resolve(root,n),b);
const buf=x=>Buffer.from(JSON.stringify(x)+'\n');
const need=(b,m)=>{if(!b)throw Error(m)};
const F=Math.fround;
const defs=[
 ['V14-Standing-Bollard',.201,.201,1.003,0x52595e],
 ['V14-Standing-Utility',.921,.433,1.122,0x747873],
 ['V14-Standing-Trash',.779,.557,.908,0x464b4c],
 ['V14-Standing-TrashAged',.775,.551,.908,0x61584d],
 ['V14-Standing-Barrier',1.566,.443,1.113,0xa7a6a0]
].map(([name,w,d,h,rgb])=>({name,w:F(w),d:F(d),h:F(h),rgb}));
const cell=(x,z,n=64)=>Math.floor(x/n)+','+Math.floor(z/n);
const overlaps=(a,b)=>a[0]<b[1]&&a[1]>b[0]&&a[2]<b[3]&&a[3]>b[2];
function bucket(map,bounds,value,n=64){
 for(let x=Math.floor(bounds[0]/n);x<=Math.floor(bounds[1]/n);x++)
  for(let z=Math.floor(bounds[2]/n);z<=Math.floor(bounds[3]/n);z++){
   const k=x+','+z;if(!map.has(k))map.set(k,[]);map.get(k).push(value);
  }
}
function near(map,b,n=64){
 const rows=new Set();
 for(let x=Math.floor(b[0]/n);x<=Math.floor(b[1]/n);x++)
  for(let z=Math.floor(b[2]/n);z<=Math.floor(b[3]/n);z++)
   for(const p of map.get(x+','+z)||[])rows.add(p);
 return rows;
}
function dist(x,z,a,b,c,d){
 const dx=c-a,dz=d-b,l=dx*dx+dz*dz,t=l?Math.max(0,Math.min(1,((x-a)*dx+(z-b)*dz)/l)):0;
 return Math.hypot(x-a-t*dx,z-b-t*dz);
}
const f=await json('furniture.index.json'),street=await json('world-street.index.json'),poses=await read('furniture-poses.bin'),mesh=await read('furniture-mesh.bin');
need(f.schema==='nyc-native-furniture.v1'&&poses.length===f.poseBytes&&mesh.length===f.meshBytes&&digest(poses)===f.poseSHA256&&digest(mesh)===f.meshSHA256,'base furniture integrity');
function sites(name){
 const out=[];
 for(const g of f.groups)if(f.types[g.type].name===name)for(let i=0;i<g.count;i++){
  const off=g.offset+i*80;out.push([poses.readFloatLE(off+48),poses.readFloatLE(off+52),poses.readFloatLE(off+56)]);
 }
 return out;
}
function expectedRows(){
 const rows=[];
 for(const def of defs)for(const [x,y,z] of sites(def.name)){
  rows.push({minX:F(x-def.w/2),maxX:F(x+def.w/2),minY:y,maxY:F(y+def.h),minZ:F(z-def.d/2),maxZ:F(z+def.d/2)});
 }
 return rows;
}
function verify(data,meta){
 need(meta?.file==='street-fixture-collision.json'&&meta.bytes===data.length&&meta.sha256===digest(data),'street collision identity');
 const p=JSON.parse(data);need(p.schema==='nyc-street-fixture-collision.v1'&&p.rows.length===meta.rows&&p.rows.length>0,'street collision count');
 need(JSON.stringify(p.rows)===JSON.stringify(expectedRows()),'street draw/collision position parity');
 const counts=Object.fromEntries(defs.map(d=>[d.name,sites(d.name).length]));
 need(Object.values(counts).every(n=>n>0)&&JSON.stringify(counts)===JSON.stringify(street.standingFixtures.counts),'standing fixture inventory');
 console.log('V14_STANDING_FIXTURES_VERIFY PASS',JSON.stringify({counts,colliders:p.rows.length}));
}
if(process.argv.includes('--verify')){
 verify(await read('street-fixture-collision.json'),street.streetFixtureCollision);
}else{
 need(!street.streetFixtureCollision&&!f.types.some(t=>defs.some(d=>d.name===t.name)),'already supplemented');
 const drains=sites('V14-Road-Drain');need(drains.length===street.surfaceFixtures?.drains&&drains.length>0,'verified drain anchors');
 const blocked=new Map(),segments=new Map();
 // Actual source building volumes. The original massing ID is repeated in
 // intersected cells; deduplicate once and retain a conservative AABB.
 const mi=await json('world-massing.index.json'),mb=await read('world-massing.bin');
 need(mi.recordBytes===48&&digest(mb)===mi.binarySHA256,'massing source hash');
 const seen=new Set();
 for(let i=0;i<mb.length;i+=48){
  const id=mb.readUInt32LE(i),mat=mb.readUInt32LE(i+4);
  if(mat>=6||seen.has(id))continue;seen.add(id);
  const [x,y,z,w,h,d,ry]=Array.from({length:7},(_,j)=>mb.readFloatLE(i+8+j*4));
  if(y-h/2>=2.5||y+h/2<=.08)continue;
  const hx=(Math.abs(Math.cos(ry))*w+Math.abs(Math.sin(ry))*d)/2,hz=(Math.abs(Math.sin(ry))*w+Math.abs(Math.cos(ry))*d)/2;
  const b=[x-hx,x+hx,z-hz,z+hz];bucket(blocked,b,b);
 }
 for(const scope of ['manhattan','outer']){
  for(const p of (await json('landmark-collision-'+scope+'.json')).rows)if(p.minY<2.5&&p.maxY>.08){
   const b=[p.minX,p.maxX,p.minZ,p.maxZ];bucket(blocked,b,b);
  }
 }
 // Existing furniture's exact transformed ground bounds, not its origin
 // alone. Architectural roofs and ground surface decals are excluded.
 for(const g of f.groups){
  const t=f.types[g.type];
  if(t.name.startsWith('Architecture-')||t.name.startsWith('V14-Road-'))continue;
  const lo=[Infinity,Infinity,Infinity],hi=[-Infinity,-Infinity,-Infinity];
  for(let i=t.offset;i<t.offset+t.vertices*16;i+=16)for(let j=0;j<3;j++){
   const v=mesh.readFloatLE(i+j*4);lo[j]=Math.min(lo[j],v);hi[j]=Math.max(hi[j],v);
  }
  for(let i=g.offset;i<g.offset+g.count*80;i+=80){
   const m=Array.from({length:16},(_,j)=>poses.readFloatLE(i+j*4));
   const l=[Infinity,Infinity,Infinity],h=[-Infinity,-Infinity,-Infinity];
   for(const x of [lo[0],hi[0]])for(const y of [lo[1],hi[1]])for(const z of [lo[2],hi[2]])for(let j=0;j<3;j++){
    const v=m[j]*x+m[j+4]*y+m[j+8]*z+m[j+12];l[j]=Math.min(l[j],v);h[j]=Math.max(h[j],v);
   }
   if(l[1]>=2.5||h[1]<=.08)continue;
   const b=[l[0],h[0],l[2],h[2]];bucket(blocked,b,b);
  }
 }
 for(const t of await json('world-tree-sites.json')){
  const r=Math.max(.35,Math.min(1.25,t.scale*.45)),b=[t.x-r,t.x+r,t.z-r,t.z+r];bucket(blocked,b,b);
 }
 function segment(a,b,c,d,clearance){
  const row=[a,b,c,d,clearance],k=[Math.min(a,c)-clearance,Math.max(a,c)+clearance,Math.min(b,d)-clearance,Math.max(b,d)+clearance];
  bucket(segments,k,row);
 }
 const actors=await json('actors.index.json');
 for(const l of actors.lanes)segment(l.x,l.z,l.x+l.dx*l.length,l.z+l.dz*l.length,2.05);
 for(const p of await json('pedestrian-routes.json'))segment(p[0],p[1],p[2],p[3],.92);
 const byTile=new Map();
 for(const [x,y,z] of drains){const k=cell(x,z,64);if(!byTile.has(k))byTile.set(k,[]);byTile.get(k).push([x,y,z]);}
 const candidates=[];
 for(const [k,anchors] of [...byTile].sort((a,b)=>a[0].localeCompare(b[0]))){
  // Deterministic spatial distribution, one accepted object per 64m tile.
  const [cx,cz]=k.split(',').map(Number),kind=((Math.imul(cx,73856093)^Math.imul(cz,19349663))>>>0)%defs.length,d=defs[kind],r=Math.hypot(d.w,d.d)/2;
  anchors.sort((a,b)=>Math.hypot(a[0]-(cx+.5)*64,a[2]-(cz+.5)*64)-Math.hypot(b[0]-(cx+.5)*64,b[2]-(cz+.5)*64));
  for(const [x,,z] of anchors.slice(0,6))for(const [dx,dz] of [[1,0],[-1,0],[0,1],[0,-1]])for(const off of [1.65,2.3,3.05,3.8]){
   const px=F(x+dx*off),pz=F(z+dz*off);
   const b=[px-d.w/2-.25,px+d.w/2+.25,pz-d.d/2-.25,pz+d.d/2+.25];
   if([...near(blocked,b)].some(o=>overlaps(b,o)))continue;
   const search=[px-r-3,px+r+3,pz-r-3,pz+r+3];
   if([...near(segments,search)].some(([a,b,c,d,m])=>dist(px,pz,a,b,c,d)<m+r+.12))continue;
   // Nine actual top-surface probes: footprint plus .12m buffer.
   const probes=[];
   for(const ox of [-d.w/2-.12,0,d.w/2+.12])for(const oz of [-d.d/2-.12,0,d.d/2+.12])probes.push({x:px+ox,z:pz+oz,s:null});
   candidates.push({k,kind,x:px,z:pz,b,probes});
  }
 }
 need(candidates.length>0&&candidates.length<250000,'candidate inventory');
 for(const stem of ['world-static','world-scenery','world-terrain']){
  const m=await json(stem+'.index.json'),g=await read(stem+'.bin'),mat=await read(stem+'.materials.bin');
  need(m.recordBytes===48&&m.binarySHA256===digest(g),'surface geometry digest');
  const c=m.cellMeters,materials=m.materialProtocol.materials,buckets=new Map();
  for(const site of candidates)for(const p of site.probes){
   const k=cell(p.x,p.z,c);if(!buckets.has(k))buckets.set(k,[]);buckets.get(k).push(p);
  }
  for(const chunk of m.chunks){
   const points=buckets.get(chunk.x+','+chunk.z);if(!points)continue;
   const sub=new Map();for(const p of points){const k=cell(p.x,p.z,4);if(!sub.has(k))sub.set(k,[]);sub.get(k).push(p);}
   for(let off=chunk.offset;off<chunk.offset+chunk.bytes;off+=48){
    const family=materials[mat.readUInt16LE(off/48*2)]?.family;
    if(!['road-surface','sidewalk','curb','park-paving'].includes(family))continue;
    const tri=[0,16,32].map(j=>[g.readFloatLE(off+j)+chunk.x*c,g.readFloatLE(off+j+4),g.readFloatLE(off+j+8)+chunk.z*c]);
    if(Math.min(...tri.map(t=>t[1]))>.4||Math.max(...tri.map(t=>t[1]))<-.1)continue;
    const a=Math.min(...tri.map(t=>t[0])),b=Math.max(...tri.map(t=>t[0])),d=Math.min(...tri.map(t=>t[2])),e=Math.max(...tri.map(t=>t[2]));
    function sample(list){for(const p of list){
     if(p.x<a-1e-6||p.x>b+1e-6||p.z<d-1e-6||p.z>e+1e-6)continue;
     const y=triangleHeight(p.x,p.z,tri);if(y===null)continue;
     if(!p.s||y>p.s.y+1e-5)p.s={family,y,conflict:false};
     else if(Math.abs(y-p.s.y)<=1e-5&&p.s.family!==family)p.s.conflict=true;
    }}
    const ix=Math.floor(a/4),jx=Math.floor(b/4),iz=Math.floor(d/4),jz=Math.floor(e/4);
    if((jx-ix+1)*(jz-iz+1)>sub.size)for(const list of sub.values())sample(list);
    else for(let x=ix;x<=jx;x++)for(let z=iz;z<=jz;z++){const list=sub.get(x+','+z);if(list)sample(list);}
   }
  }
 }
 const accepted=[],used=new Set();
 for(const s of candidates){
  if(used.has(s.k)||s.probes.some(p=>p.s?.family!=='sidewalk'||p.s.conflict))continue;
  const ys=s.probes.map(p=>p.s.y);if(Math.max(...ys)-Math.min(...ys)>.018)continue;
  if([...near(blocked,s.b)].some(o=>overlaps(s.b,o)))continue;
  const y=F(Math.max(...ys));accepted.push({...s,y});used.add(s.k);bucket(blocked,s.b,s.b);
 }
 // Append exact-scale box fallback and original source placement transform.
 // Same persistent obstacles exist at every LOD, including pressure fallback.
 const meshes=[mesh],instances=[poses],types=f.types,groups=f.groups;
 let meshBytes=mesh.length,poseBytes=poses.length;
 const counts={};
 for(const [kind,d] of defs.entries()){
  const rows=accepted.filter(s=>s.kind===kind);counts[d.name]=rows.length;
  need(rows.length>0,'no admissible '+d.name);
  const x=d.w/2,z=d.d/2,h=d.h;
  const corners=[[-x,0,-z],[x,0,-z],[x,0,z],[-x,0,z],[-x,h,-z],[x,h,-z],[x,h,z],[-x,h,z]];
  const indices=[[0,1,2,3],[4,7,6,5],[0,4,5,1],[1,5,6,2],[2,6,7,3],[3,7,4,0]];
  const v=Buffer.alloc(36*16);let off=0;
  for(const [a,b,c,e] of indices)for(const j of [a,b,c,a,c,e])for(const p of [...corners[j],0]){v.writeFloatLE(p,off);off+=4;}
  const type=types.length;types.push({name:d.name,offset:meshBytes,vertices:36});meshes.push(v);meshBytes+=v.length;
  const cells=new Map();
  for(const p of rows){const k=cell(p.x,p.z,128);if(!cells.has(k))cells.set(k,[]);cells.get(k).push(p);}
  for(const [k,ps] of [...cells].sort((a,b)=>a[0].localeCompare(b[0]))){
   const [cx,cz]=k.split(',').map(Number),data=Buffer.alloc(ps.length*80);
   for(const [i,p] of ps.entries())[1,0,0,0,0,1,0,0,0,0,1,0,p.x,p.y,p.z,1,d.rgb,0,0,0].forEach((n,j)=>data.writeFloatLE(n,i*80+j*4));
   const r=Math.hypot(d.w,d.d)/2;
   groups.push({type,offset:poseBytes,count:ps.length,x:cx,z:cz,minX:Math.min(...ps.map(p=>p.x-r)),maxX:Math.max(...ps.map(p=>p.x+r)),minZ:Math.min(...ps.map(p=>p.z-r)),maxZ:Math.max(...ps.map(p=>p.z+r))});
   instances.push(data);poseBytes+=data.length;
  }
 }
 const newMesh=Buffer.concat(meshes),newPoses=Buffer.concat(instances);
 const n=accepted.length;f.instanceCount+=n;f.expandedTriangles+=n*12;f.meshBytes=newMesh.length;f.poseBytes=newPoses.length;f.meshSHA256=digest(newMesh);f.poseSHA256=digest(newPoses);
 street.furnitureInstances=f.instanceCount;street.furnitureTriangles=f.expandedTriangles;
 street.captureStats.furnitureMeshes+=defs.length;street.captureStats.furnitureInstances+=n;street.captureStats.furnitureTriangles+=n*12;
 street.standingFixtures={schema:1,counts,anchorTiles:byTile.size,eligibleCandidates:candidates.length,policy:'verified-sidewalk-support-and-route-clearance-v1'};
 const boxes=[];
 for(const d of defs)for(const g of groups.filter(g=>types[g.type].name===d.name))for(let i=g.offset;i<g.offset+g.count*80;i+=80){
  const x=newPoses.readFloatLE(i+48),y=newPoses.readFloatLE(i+52),z=newPoses.readFloatLE(i+56);
  boxes.push({minX:F(x-d.w/2),maxX:F(x+d.w/2),minY:y,maxY:F(y+d.h),minZ:F(z-d.d/2),maxZ:F(z+d.d/2)});
 }
 const collision=buf({schema:'nyc-street-fixture-collision.v1',rows:boxes});
 need(boxes.length===n&&collision.length<8*1024*1024,'standing collision budget');
 street.streetFixtureCollision={file:'street-fixture-collision.json',bytes:collision.length,sha256:digest(collision),rows:n};
 await write('furniture-mesh.bin',newMesh);await write('furniture-poses.bin',newPoses);await write('furniture.index.json',buf(f));
 await write('street-fixture-collision.json',collision);await write('world-street.index.json',buf(street));
 console.log('V14_STANDING_FIXTURES_BUILD',JSON.stringify(street.standingFixtures),n);
}
