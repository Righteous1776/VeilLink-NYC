// V15: drape original V14 ground surfaces over the authenticated 1 m survey lattice.
// Candidate only: do not install over the legacy world until all layers are aligned.
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {createHash} from 'node:crypto';
import {writeVertexAttributes} from './geometry-attributes.mjs';
import {pilotCoordinate} from './v15-coordinate-parity.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const [dem,world,out]=process.argv.slice(2).map(p=>resolve(p));
if(!dem||!world||!out||new Set([dem,world,out]).size!==3)throw Error('usage: DEM WORLD OUTPUT');
const read=async (root,name)=>readFile(resolve(root,name));
const json=async (root,name)=>JSON.parse(await read(root,name));
const di=await json(dem,'index.json'),db=await read(dem,'height.bin');
const receipt=await json(dem,'source-receipt.json');
if(di.format!=='NYCELEV-PACK1'||di.verticalDatum!=='NAVD88'||di.spacing!==1||di.tiles.length!==256||di.byteCount!==db.length||receipt.mosaicSamplesSHA256!=='ecab5f8625b793b8dbb7d695bd2d11b3d30ff03a49ee9d4704e6357f572a6386')throw Error('wrong surveyed pilot');
const heightNodes=new Map();let offset=0;
for(const r of di.tiles){
  if(!Number.isInteger(r.x)||!Number.isInteger(r.z)||r.x< -8||r.x>7||r.z< -8||r.z>7||r.offset!==offset||r.length!==16924)throw Error('DEM span');
  const b=db.subarray(offset,offset+r.length);offset+=r.length;
  if(sha(b)!==r.sha256||b.toString('ascii',0,8)!=='NYCELEV1'||b.readInt32LE(8)!==r.x||b.readInt32LE(12)!==r.z||b.readUInt32LE(16)!==1||b.readUInt32LE(20)!==65)throw Error('DEM identity');
  const key=r.x+','+r.z;if(heightNodes.has(key))throw Error('duplicate DEM cell');
  const h=new Int32Array(4225);for(let i=0;i<h.length;i++){h[i]=b.readInt32LE(24+4*i);if(Math.abs(h[i])>1000000)throw Error('invalid pilot height');}
  heightNodes.set(key,h);
}
if(offset!==db.length)throw Error('DEM length');
function node(x,z){
  const cx=Math.min(7,Math.floor(x/64)),cz=Math.min(7,Math.floor(z/64)),h=heightNodes.get(cx+','+cz);
  if(!h||x< -512||x>512||z< -512||z>512)return null;
  return h[(z-cz*64)*65+x-cx*64]/100;
}
function plane(x,z,fx,fz){
  const a=node(x,z),b=node(x+1,z),c=node(x,z+1),d=node(x+1,z+1);
  if([a,b,c,d].includes(null))throw Error('missing survey');
  return fx>=fz?a+(b-a)*fx+(d-b)*fz:a+(d-c)*fx+(c-a)*fz;
}
function sample(x,z){
  if(!Number.isFinite(x)||!Number.isFinite(z)||x< -512||x>512||z< -512||z>512)return null;
  const a=Math.min(511,Math.floor(x)),b=Math.min(511,Math.floor(z));
  return plane(a,b,x-a,z-b);
}
// Affine clipping preserves source Y offsets and UVs, including clipped vertices.
function clip(poly,dist){
  const result=[];
  for(let i=0;i<poly.length;i++){
    const a=poly[i],b=poly[(i+1)%poly.length],da=dist(a),db=dist(b);
    if(da>=0)result.push(a);
    if((da>=0)!==(db>=0)){const t=da/(da-db);result.push(a.map((v,k)=>v+(b[k]-v)*t));}
  }return result;
}
const areaXZ=(a,b,c)=>Math.abs((b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0]))/2;
const families=new Set(['road-surface','sidewalk','curb','park-paving','park-lawn']);
const manifest={schema:'nyc-v15-draped-ground-candidate.v1',sourceWorldArtifact:16063494903,sourceElevationArtifact:16132741457,sourceLatticeSHA256:receipt.mosaicSamplesSHA256,verticalDatum:'NAVD88',spacingMeters:1,geometryRecordBytes:36,attributeRecordBytes:84,metalRecordBytes:48,metalAttributeRecordBytes:36,horizontalQuantizationMeters:1/16384,pageTriangleLimit:16000,physicsCellLimit:131072,tiles:[],families:{},unresolved:{verticalOrDegenerate:0,nonGround:0},sourceProjectedArea:0,outputProjectedArea:0,status:'candidate-not-active'};
await mkdir(out,{recursive:false});
const si=await json(world,'world-static.index.json'),sb=await read(world,'world-static.bin'),mb=await read(world,'world-static.materials.bin'),ab=await read(world,'world-static.attributes.bin');
if(si.schema!=='nyc-native-static.v1'||si.cellMeters!==64||si.recordBytes!==48||sb.length!==si.bytes||sha(sb)!==si.binarySHA256||sha(mb)!==si.materialProtocol.sha256||sha(ab)!==si.attributeProtocol.sha256||mb.length!==si.fragments*2||ab.length!==si.fragments*36)throw Error('source static pack integrity');
const mats=si.materialProtocol.materials;
for(const row of si.chunks){
  if(row.x< -8||row.x>7||row.z< -8||row.z>7)continue;
  if(row.offset%48||row.bytes!==row.count*48||row.offset<0||row.offset+row.bytes>sb.length)throw Error('source cell span');
  const first=row.offset/48,baseX=row.x*64,baseZ=row.z*64;
  const geometry=sb.subarray(row.offset,row.offset+row.bytes);
  if(sha(geometry)!==row.sha256)throw Error('source cell digest');
  let g=[],attrs=[],sourceCount=0,areaIn=0,areaOut=0,quantizedArea=0;
  for(let k=0;k<row.count;k++){
    const id=mb.readUInt16LE((first+k)*2),material=mats[id];
    if(!material||!families.has(material.family)){manifest.unresolved.nonGround++;continue;}
    const p=[];
    let uvValid=true;
    for(let v=0;v<3;v++){
      const at=k*48+v*16,attr=(first+k)*36+v*12;
      const flags=ab.readUInt32LE(attr),valid=Boolean(flags&0x80000000);
      uvValid=uvValid&&valid;
      p.push([geometry.readFloatLE(at)+baseX,geometry.readFloatLE(at+4),geometry.readFloatLE(at+8)+baseZ,valid?ab.readFloatLE(attr+4):0,valid?ab.readFloatLE(attr+8):0]);
    }
    if(p.some(v=>!v.every(Number.isFinite)))throw Error('nonfinite source geometry');
    // Keep only ground-level, horizontally projected surfaces. Vertical curb
    // sides and elevated or ambiguous objects require separate reconstruction.
    const original=areaXZ(...p);
    if(original<1e-9||p.some(v=>v[1]<-.1||v[1]>.5)){manifest.unresolved.verticalOrDegenerate++;continue;}
    areaIn+=original;sourceCount++;
    const loX=Math.max(baseX,Math.floor(Math.min(...p.map(v=>v[0])))),hiX=Math.min(baseX+63,Math.floor(Math.max(...p.map(v=>v[0]))));
    const loZ=Math.max(baseZ,Math.floor(Math.min(...p.map(v=>v[2])))),hiZ=Math.min(baseZ+63,Math.floor(Math.max(...p.map(v=>v[2]))));
    for(let z=loZ;z<=hiZ;z++)for(let x=loX;x<=hiX;x++){
      const box=clip(clip(clip(clip(p,v=>v[0]-x),v=>x+1-v[0]),v=>v[2]-z),v=>z+1-v[2]);
      for(const sign of [-1,1]){
        const poly=clip(box,v=>sign*((v[0]-x)-(v[2]-z)));
        for(let j=1;j+1<poly.length;j++){
          const q=[poly[0],poly[j],poly[j+1]],a=areaXZ(...q);
          if(a<1e-10)continue;
          const lifted=q.map(v=>{
            const X=pilotCoordinate(v[0]),Z=pilotCoordinate(v[2]);
            return [X,Math.fround(v[1]+sample(X,Z)),Z];
          });
          const [A,B,C]=lifted,u=B.map((v,i)=>v-A[i]),w=C.map((v,i)=>v-A[i]);
          let normal=[u[1]*w[2]-u[2]*w[1],u[2]*w[0]-u[0]*w[2],u[0]*w[1]-u[1]*w[0]];
          if(normal[1]<0){[lifted[1],lifted[2]]=[lifted[2],lifted[1]];[q[1],q[2]]=[q[2],q[1]];normal=normal.map(v=>-v);}
          const len=Math.hypot(...normal);
          // Float32 can merge extremely thin clipped slivers. Only discard
          // unrepresentable fragments if total projected loss remains bounded.
          if(Math.abs(normal[1])<=1e-9){
            manifest.unresolved.quantizedSlivers=(manifest.unresolved.quantizedSlivers??0)+1;
            continue;
          }
          quantizedArea+=Math.abs(normal[1])/2;
          normal=normal.map(v=>v/len);
          g.push(...lifted.flat());
          // Per triangle: material ID + UV flag, original source fragment ID,
          // and three (normal xyz, uv xy, original relative Y) float tuples.
          attrs.push(id,uvValid?1:0,first+k);
          for(const v of q)attrs.push(...normal,uvValid?v[3]:0,uvValid?v[4]:0,v[1]);
          areaOut+=a;
          manifest.families[material.family]=(manifest.families[material.family]??0)+1;
          if(g.length/9>131072)throw Error('candidate cell exceeds surveyed physics budget '+row.x+','+row.z);
        }
      }
    }
  }
  if(Math.abs(areaIn-areaOut)>Math.max(.002,areaIn*1e-6)||Math.abs(areaIn-quantizedArea)>Math.max(.02,areaIn*1e-5))throw Error('projected coverage loss '+row.x+','+row.z);
  if(!g.length)continue;
  const count=g.length/9,gb=Buffer.alloc(g.length*4),attr=Buffer.alloc(count*84);
  g.forEach((v,i)=>gb.writeFloatLE(v,i*4));
  for(let i=0;i<count;i++){
    const j=i*21,o=i*84;
    attr.writeUInt32LE(attrs[j],o);attr.writeUInt32LE(attrs[j+1],o+4);attr.writeUInt32LE(attrs[j+2],o+8);
    for(let k=3;k<21;k++)attr.writeFloatLE(attrs[j+k],o+k*4);
  }
  const name=row.x+'_'+row.z;
  await writeFile(resolve(out,name+'.tri'),gb);await writeFile(resolve(out,name+'.attr'),attr);
  const pages=[];
  for(let start=0;start<count;start+=16000){
    const n=Math.min(16000,count-start),page=pages.length,stem=name+'_p'+page;
    const metal=Buffer.alloc(n*48),materialIDs=Buffer.alloc(n*2),attributes=Buffer.alloc(n*36);
    for(let i=0;i<n;i++){
      const k=start+i,attrOffset=k*84,id=attr.readUInt32LE(attrOffset),uv=attr.readUInt32LE(attrOffset+4);
      materialIDs.writeUInt16LE(id,i*2);
      for(let v=0;v<3;v++){
        const q=(k*9+v*3)*4,d=i*48+v*16,a=attrOffset+12+v*24;
        metal.writeFloatLE(gb.readFloatLE(q)-baseX,d);
        metal.writeFloatLE(gb.readFloatLE(q+4),d+4);
        metal.writeFloatLE(gb.readFloatLE(q+8)-baseZ,d+8);
        metal.writeFloatLE(mats[id].legacyRGB,d+12);
        writeVertexAttributes(attributes,i*36+v*12,[0,0,0,attr.readFloatLE(a),attr.readFloatLE(a+4),attr.readFloatLE(a+8),attr.readFloatLE(a+12),attr.readFloatLE(a+16),1,uv]);
        // Decode local float coordinates back to world. Exact shared Y is mandatory.
        if(Math.fround(metal.readFloatLE(d)+baseX)!==gb.readFloatLE(q)||metal.readFloatLE(d+4)!==gb.readFloatLE(q+4)||Math.fround(metal.readFloatLE(d+8)+baseZ)!==gb.readFloatLE(q+8))throw Error('Metal/native coordinate mismatch');
      }
    }
    await writeFile(resolve(out,stem+'.metal'),metal);
    await writeFile(resolve(out,stem+'.mat'),materialIDs);
    await writeFile(resolve(out,stem+'.uvn'),attributes);
    pages.push({page,stem,firstTriangle:start,triangles:n,geometrySHA256:sha(metal),materialSHA256:sha(materialIDs),attributeSHA256:sha(attributes)});
  }
  manifest.tiles.push({x:row.x,z:row.z,triangles:count,sourceTriangles:sourceCount,geometrySHA256:sha(gb),attributeSHA256:sha(attr),pages,projectedAreaLoss:areaIn-quantizedArea});
  manifest.sourceProjectedArea+=areaIn;manifest.outputProjectedArea+=areaOut;
}
if(!manifest.tiles.length)throw Error('no aligned source surfaces');
// Candidate rigid-building translations, deduplicated source IDs. Record
// footing relief so no high-relief base can be silently accepted.
const mi=await json(world,'world-massing.index.json'),mass=await read(world,'world-massing.bin');
if(mi.schema!=='nyc-native-massing.v2'||mi.recordBytes!==48||mi.cellMeters!==64||mass.length!==mi.bytes||sha(mass)!==mi.binarySHA256)throw Error('massing integrity');
const seen=new Set(),found=[];
for(const row of mi.chunks){
  if(row.x< -8||row.x>7||row.z< -8||row.z>7)continue;
  const b=mass.subarray(row.offset,row.offset+row.bytes);
  if(sha(b)!==row.sha256||b.length!==row.count*48)throw Error('massing cell digest');
  for(let i=0;i<b.length;i+=48){
    const id=b.readUInt32LE(i),mat=b.readUInt32LE(i+4);
    if(seen.has(id)||mat>=6)continue;seen.add(id);
    const [x,y,z,w,h,d,ry]=Array.from({length:7},(_,k)=>b.readFloatLE(i+8+k*4));
    if(![x,y,z,w,h,d,ry].every(Number.isFinite)||Math.min(w,h,d)<=0)throw Error('building record');
    const anchor=sample(x,z);if(anchor===null)continue;
    const c=Math.cos(ry),s=Math.sin(ry);
    const heights=[anchor];
    for(const u of [-w/2,0,w/2])for(const v of [-d/2,0,d/2])heights.push(sample(x+u*c+v*s,z-u*s+v*c));
    if(heights.includes(null)){found.push({id,status:'boundary-review'});continue;}
    const min=Math.min(...heights),max=Math.max(...heights);
    found.push({id,x,z,originalBase:y-h/2,offsetY:anchor,foundationSampleMin:min,foundationSampleMax:max,relief:max-min,status:'requires-foundation-review'});
  }
}
const building=JSON.stringify({schema:'nyc-v15-building-foundation-candidate.v1',status:'not-applied',records:found});
await writeFile(resolve(out,'building-foundations.json'),building);
await writeFile(resolve(out,'materials.json'),JSON.stringify(mats));
manifest.buildingCandidates=found.length;manifest.buildingSHA256=sha(building);
manifest.sourceStaticSHA256=si.binarySHA256;manifest.sourceMassingSHA256=mi.binarySHA256;
manifest.triangles=manifest.tiles.reduce((s,t)=>s+t.triangles,0);
await writeFile(resolve(out,'alignment-index.json'),JSON.stringify(manifest));
console.log(JSON.stringify({...manifest,tiles:manifest.tiles.length}));
