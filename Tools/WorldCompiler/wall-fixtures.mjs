// Append wall-mounted source fixtures only to admitted building faces.
// Every placement is independently derived from the verified building
// massing and original storefront light directions. Never add ground obstacles.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
const root=resolve(process.argv[2]||'Build/NativeWorld');
const read=n=>readFile(resolve(root,n)),json=async n=>JSON.parse(await read(n)),write=(n,b)=>writeFile(resolve(root,n),b);
const hash=b=>createHash('sha256').update(b).digest('hex'),encode=o=>Buffer.from(JSON.stringify(o)+'\n');
const need=(v,m)=>{if(!v)throw Error(m)},F=Math.fround,cell=(x,z,n=64)=>Math.floor(x/n)+','+Math.floor(z/n);
const name='V14-Standing-WallLamp',height=5.8,lo=[-.194,-.396,0],hi=[.194,1.281,.808];
const index=await json('world-massing.index.json'),mass=await read('world-massing.bin');
need(index.recordBytes===48 && hash(mass)===index.binarySHA256,'wall source massing');
const f=await json('furniture.index.json'),street=await json('world-street.index.json'),poses=await read('furniture-poses.bin'),mesh=await read('furniture-mesh.bin');
need(f.schema==='nyc-native-furniture.v1'&&poses.length===f.poseBytes&&mesh.length===f.meshBytes&&hash(poses)===f.poseSHA256&&hash(mesh)===f.meshSHA256&&street.streetFixtureCollision,'base standing world');
const lights=await json('world-lamps.json'),buildings=new Map(),bins=new Map(),blocked=new Map();
function add(map,b,entry){
 for(let x=Math.floor(b[0]/64);x<=Math.floor(b[1]/64);x++)for(let z=Math.floor(b[2]/64);z<=Math.floor(b[3]/64);z++){
  const k=x+','+z;if(!map.has(k))map.set(k,[]);map.get(k).push(entry);
 }
}
function query(map,b){
 const out=new Set();
 for(let x=Math.floor(b[0]/64);x<=Math.floor(b[1]/64);x++)for(let z=Math.floor(b[2]/64);z<=Math.floor(b[3]/64);z++)
  for(const v of map.get(x+','+z)||[])out.add(v);
 return out;
}
const overlap=(a,b)=>a[0]<b[1]&&a[1]>b[0]&&a[2]<b[3]&&a[3]>b[2]&&a[4]<b[5]&&a[5]>b[4];
for(let i=0;i<mass.length;i+=48){
 const id=mass.readUInt32LE(i),mat=mass.readUInt32LE(i+4);
 if(mat>=6||buildings.has(id))continue;
 const [x,y,z,w,h,d,ry]=Array.from({length:7},(_,j)=>mass.readFloatLE(i+8+j*4));
 const c=Math.cos(ry),s=Math.sin(ry),ex=(Math.abs(c)*w+Math.abs(s)*d)/2,ez=(Math.abs(s)*w+Math.abs(c)*d)/2;
 const b=[x-ex,x+ex,z-ez,z+ez,y-h/2,y+h/2],p={id,x,y,z,w,h,d,c,s,b};
 buildings.set(id,p);
 if(b[4]>height+hi[1]||b[5]<height+lo[1])continue;
 add(bins,[b[0]-3,b[1]+3,b[2]-3,b[3]+3],p);
}
// Reserve the envelopes of architectural appendages, elevated fixtures,
// trees and special landmarks that overlap the lamp's entire vertical band.
for(const g of f.groups){
 const t=f.types[g.type];
 if(t.name===name||t.name.startsWith('V14-Road-'))continue;
 const l=[Infinity,Infinity,Infinity],h=[-Infinity,-Infinity,-Infinity];
 for(let i=t.offset;i<t.offset+t.vertices*16;i+=16)for(let j=0;j<3;j++){const v=mesh.readFloatLE(i+j*4);l[j]=Math.min(l[j],v);h[j]=Math.max(h[j],v);}
 for(let i=g.offset;i<g.offset+g.count*80;i+=80){
  const m=Array.from({length:16},(_,j)=>poses.readFloatLE(i+j*4)),mn=[Infinity,Infinity,Infinity],mx=[-Infinity,-Infinity,-Infinity];
  for(const x of [l[0],h[0]])for(const y of [l[1],h[1]])for(const z of [l[2],h[2]])for(let j=0;j<3;j++){
   const v=m[j]*x+m[j+4]*y+m[j+8]*z+m[j+12];mn[j]=Math.min(mn[j],v);mx[j]=Math.max(mx[j],v);
  }
  const b=[mn[0]-.1,mx[0]+.1,mn[2]-.1,mx[2]+.1,mn[1]-.1,mx[1]+.1];
  if(b[4]<height+hi[1]&&b[5]>height+lo[1])add(blocked,b,b);
 }
}
for(const scope of ['manhattan','outer'])for(const p of (await json('landmark-collision-'+scope+'.json')).rows){
 const b=[p.minX,p.maxX,p.minZ,p.maxZ,p.minY,p.maxY];if(b[4]<height+hi[1]&&b[5]>height+lo[1])add(blocked,b,b);
}
for(const t of await json('world-tree-sites.json')){
 const r=2.5,b=[t.x-r,t.x+r,t.z-r,t.z+r,0,30];if([t.x,t.z].every(Number.isFinite))add(blocked,b,b);
}
function fit(l,p){
 const dx=l.tx-l.x,dz=l.tz-l.z,n=Math.hypot(dx,dz);
 if(n<.1||n>5||p.b[4]>height+lo[1]-.05||p.b[5]<height+hi[1]+.05)return null;
 const lx=(l.x-p.x)*p.c-(l.z-p.z)*p.s,lz=(l.x-p.x)*p.s+(l.z-p.z)*p.c;
 let best;
 for(const [axis,sgn,nx,nz] of [[0,1,p.c,-p.s],[0,-1,-p.c,p.s],[1,1,p.s,p.c],[1,-1,-p.s,-p.c]]){
  if((dx*nx+dz*nz)/n<.995)continue;
  const u=axis?lz:lx,v=axis?lx:lz,half=axis?p.d/2:p.w/2,other=axis?p.w/2:p.d/2,delta=u*sgn-half;
  if(delta<-.03||delta>2.2||Math.abs(v)>other-.45)continue;
  const x=F(l.x-nx*delta+nx*.004),z=F(l.z-nz*delta+nz*.004);
  if(!best||Math.abs(delta)<best.score)best={building:p.id,x,z,nx:F(nx),nz:F(nz),score:Math.abs(delta)};
 }
 return best;
}
function bounds(p){
 const xs=[],zs=[];
 for(const x of [lo[0],hi[0]])for(const z of [lo[2],hi[2]]){
  xs.push(p.x+p.nz*x+p.nx*z);zs.push(p.z-p.nx*x+p.nz*z);
 }
 return [F(Math.min(...xs)),F(Math.max(...xs)),F(Math.min(...zs)),F(Math.max(...zs)),F(height+lo[1]),F(height+hi[1])];
}
const accepted=[],used=new Set();
let candidates=0;
for(const [light,l] of lights.entries()){
 if(l.store!==true)continue;
 const fits=[...(bins.get(cell(l.x,l.z))||[])].map(p=>fit(l,p)).filter(Boolean).sort((a,b)=>a.score-b.score||a.building-b.building);
 if(!fits.length)continue;
 candidates++;
 for(const p of fits){
  const k=cell(p.x,p.z),b=bounds(p);if(used.has(k))continue;
  if([...query(blocked,b)].some(o=>overlap(b,o)))continue;
  if([...query(bins,b)].some(o=>o.id!==p.building&&overlap(b,o.b)))continue;
  const site={light,building:p.building,x:p.x,z:p.z,nx:p.nx,nz:p.nz};
  accepted.push(site);used.add(k);add(blocked,b,b);break;
 }
}
need(accepted.length>0&&accepted.length<=10000,'wall site budget');
const collision=encode({schema:'nyc-wall-fixture-collision.v1',rows:accepted.map(p=>{
 const [minX,maxX,minZ,maxZ,minY,maxY]=bounds(p);return {minX,maxX,minY,maxY,minZ,maxZ};
})});
const sites=encode({schema:1,sites:accepted});
if(process.argv.includes('--verify')){
 const meta=street.wallFixtureCollision,smeta=street.wallFixtureSites;
 need(meta?.file==='wall-fixture-collision.json'&&smeta?.file==='wall-fixture-sites.json','wall descriptors');
 // Existing appended lamp group was excluded from reservation above; the
 // same original source inputs must reproduce every accepted site exactly.
 need(hash(sites)===smeta.sha256&&sites.equals(await read(smeta.file))&&smeta.bytes===sites.length&&smeta.rows===accepted.length,'wall mount regeneration');
 need(hash(collision)===meta.sha256&&collision.equals(await read(meta.file))&&meta.bytes===collision.length&&meta.rows===accepted.length,'wall collision regeneration');
 const actual=[];
 for(const g of f.groups)if(f.types[g.type].name===name)for(let j=0;j<g.count;j++){
  const i=g.offset+j*80;actual.push([0,2,8,10,12,13,14].map(k=>poses.readFloatLE(i+k*4)));
 }
 need(actual.length===accepted.length&&JSON.stringify(actual)===JSON.stringify(accepted.map(p=>[p.nz,-p.nx,p.nx,p.nz,p.x,F(height),p.z])),'wall placement parity');
 console.log('V14_WALL_FIXTURES_VERIFY PASS',accepted.length);
}else{
 need(!street.wallFixtureCollision&&!f.types.some(t=>t.name===name),'already wall supplemented');
 // Three box components approximate the source silhouette at distance.
 const vertices=[];
 function box(x0,x1,y0,y1,z0,z1,tag){
  const c=[[x0,y0,z0],[x1,y0,z0],[x1,y0,z1],[x0,y0,z1],[x0,y1,z0],[x1,y1,z0],[x1,y1,z1],[x0,y1,z1]];
  for(const [a,b,d,e] of [[0,1,2,3],[4,7,6,5],[0,4,5,1],[1,5,6,2],[2,6,7,3],[3,7,4,0]])for(const i of [a,b,d,a,d,e])vertices.push(...c[i],tag);
 }
 box(-.10,.10,-.395,.15,0,.04,0);
 box(-.04,.04,-.08,.02,.02,.61,0);
 box(-.19,.19,.47,1.28,.43,.807,0);
 const v=Buffer.alloc(vertices.length*4);vertices.forEach((n,i)=>v.writeFloatLE(n,i*4));
 const p=Buffer.alloc(accepted.length*80);
 // Keep deterministic source order. One instance group per 64m cell.
 const type=f.types.length;f.types.push({name,offset:mesh.length,vertices:vertices.length/4});
 for(const [i,s] of accepted.entries()){
  [s.nz,0,-s.nx,0,0,1,0,0,s.nx,0,s.nz,0,s.x,height,s.z,1,0x30363a,0,0,0].forEach((n,j)=>p.writeFloatLE(n,i*80+j*4));
  const b=bounds(s);f.groups.push({type,offset:poses.length+i*80,count:1,x:Math.floor(s.x/128),z:Math.floor(s.z/128),minX:b[0],maxX:b[1],minZ:b[2],maxZ:b[3]});
 }
 const a=Buffer.concat([mesh,v]),b=Buffer.concat([poses,p]),n=accepted.length;
 f.instanceCount+=n;f.expandedTriangles+=n*vertices.length/12;f.meshBytes=a.length;f.poseBytes=b.length;f.meshSHA256=hash(a);f.poseSHA256=hash(b);
 street.furnitureInstances=f.instanceCount;street.furnitureTriangles=f.expandedTriangles;
 street.captureStats.furnitureMeshes++;street.captureStats.furnitureInstances+=n;street.captureStats.furnitureTriangles+=n*vertices.length/12;
 street.wallFixtureSites={file:'wall-fixture-sites.json',bytes:sites.length,rows:n,sha256:hash(sites)};
 street.wallFixtureCollision={file:'wall-fixture-collision.json',bytes:collision.length,rows:n,sha256:hash(collision)};
 await write('furniture-mesh.bin',a);await write('furniture-poses.bin',b);await write('furniture.index.json',encode(f));
 await write('wall-fixture-sites.json',sites);await write('wall-fixture-collision.json',collision);await write('world-street.index.json',encode(street));
 console.log('V14_WALL_FIXTURES_BUILD',JSON.stringify({candidates,accepted:n}));
}
