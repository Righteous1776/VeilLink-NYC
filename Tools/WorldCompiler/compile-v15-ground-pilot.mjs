// Build a real-survey ground mesh candidate and terrain-sampled road profiles.
// No default world replacement. Road centerlines are NOT verified bridge/deck elevations.
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {createHash} from 'node:crypto';
import {GEO} from '../../Engine/Scene/js/nyc-geodata.js';
const [input,output]=process.argv.slice(2).map(p=>resolve(p));
if(!input||!output||input===output)throw Error('usage: input output');
const sha=b=>createHash('sha256').update(b).digest('hex');
const index=JSON.parse(await readFile(resolve(input,'index.json'),'utf8'));
const receipt=JSON.parse(await readFile(resolve(input,'source-receipt.json'),'utf8'));
const binary=await readFile(resolve(input,'height.bin'));
if(index.format!=='NYCELEV-PACK1'||index.verticalDatum!=='NAVD88'||index.spacing!==1||index.byteCount!==binary.length||index.tiles.length!==256||receipt.catalogSHA256==null||receipt.validNodes!==1050625||receipt.totalNodes!==1050625)throw Error('pilot identity/coverage');
const tiles=new Map(),step=4,n=17;
let offset=0;
for(const r of index.tiles){
  if(!Number.isInteger(r.x)||!Number.isInteger(r.z)||r.x< -8||r.x>7||r.z< -8||r.z>7||r.offset!==offset||r.length!==16924)throw Error('tile extent');
  const raw=binary.subarray(r.offset,r.offset+r.length);offset+=r.length;
  if(sha(raw)!==r.sha256||raw.toString('ascii',0,8)!=='NYCELEV1'||raw.readInt32LE(8)!==r.x||raw.readInt32LE(12)!==r.z||raw.readUInt32LE(16)!==1||raw.readUInt32LE(20)!==65)throw Error('tile identity');
  const key=r.x+','+r.z;if(tiles.has(key))throw Error('duplicate cell');
  const h=new Int32Array(65*65);
  for(let i=0;i<h.length;i++){h[i]=raw.readInt32LE(24+i*4);if(Math.abs(h[i])>1000000)throw Error('missing or invalid height in complete pilot');}
  tiles.set(key,{x:r.x,z:r.z,h});
}
if(offset!==binary.length)throw Error('pack span');
const at=(t,i,j)=>t.h[j*65+i]/100;
function sample(t,u,v){
  if(u<0||v<0||u>64||v>64)return null;
  const i=Math.min(n-2,Math.floor(u/step)),j=Math.min(n-2,Math.floor(v/step));
  const x=i*step,z=j*step,fx=(u-x)/step,fz=(v-z)/step;
  const a=at(t,x,z),b=at(t,x+step,z),c=at(t,x,z+step),d=at(t,x+step,z+step);
  return fx>=fz?a+(b-a)*fx+(d-b)*fz:a+(d-c)*fx+(c-a)*fz;
}
function height(x,z){
  const cx=Math.min(7,Math.floor(x/64)),cz=Math.min(7,Math.floor(z/64));
  const t=tiles.get(cx+','+cz);return t?sample(t,x-cx*64,z-cz*64):null;
}
await mkdir(output,{recursive:false});
let count=0,errorMax=0,errorSq=0,errorN=0;
const rows=[];
for(const t of tiles.values()){
  const {x,z}=t;
  for(const [dx,dz] of [[1,0],[0,1]]){
    const q=tiles.get((x+dx)+','+(z+dz));if(!q)continue;
    for(let k=0;k<=64;k++)if(at(t,dx?64:k,dz?64:k)!==at(q,dx?0:k,dz?0:k))throw Error('seam');
  }
  const mesh=Buffer.alloc(512*36);let pos=0;
  const emit=(i,j)=>{mesh.writeFloatLE(x*64+i,pos);mesh.writeFloatLE(at(t,i,j),pos+4);mesh.writeFloatLE(z*64+j,pos+8);pos+=12};
  for(let j=0;j<64;j+=step)for(let i=0;i<64;i+=step){
    emit(i,j);emit(i+step,j+step);emit(i+step,j);
    emit(i,j);emit(i,j+step);emit(i+step,j+step);
  }
  if(pos!==mesh.length)throw Error('mesh byte count');
  for(let j=0;j<=64;j++)for(let i=0;i<=64;i++){
    const e=Math.abs(sample(t,i,j)-at(t,i,j));errorMax=Math.max(errorMax,e);errorSq+=e*e;errorN++;
  }
  const file=x+'_'+z+'.tri';await writeFile(resolve(output,file),mesh);
  rows.push({x,z,file,triangles:512,bytes:mesh.length,sha256:sha(mesh)});count+=512;
}
// Sample existing source centerlines at <=4 m intervals, restricted to pilot.
// Segment IDs preserved; no assertion that centerline ground is a road deck.
const roads=[];
for(const [id,r] of GEO.roads.entries()){
  const pts=r[5];
  if(!Array.isArray(pts)||pts.length%2)throw Error('source road schema');
  for(let k=0;k+3<pts.length;k+=2){
    const [x,z,X,Z]=pts.slice(k,k+4);
    if(Math.max(x,X)<-512||Math.min(x,X)>512||Math.max(z,Z)<-512||Math.min(z,Z)>512)continue;
    const len=Math.hypot(X-x,Z-z);if(!len)continue;
    const n=Math.ceil(len/4);if(n>100000)throw Error('road segment budget');
    let run=[];
    const flush=()=>{if(run.length>=2)roads.push({sourceID:id,segment:k/2,name:r[0],points:run});run=[]};
    for(let j=0;j<=n;j++){
      const a=x+(X-x)*j/n,b=z+(Z-z)*j/n,h=height(a,b);
      if(h===null){flush();continue;}run.push([a,h,b]);
    }
    flush();
  }
}
const profile=JSON.stringify({schema:'nyc-survey-ground-road-profile.v1',status:'terrain-reference-not-verified-road-deck',roads});
await writeFile(resolve(output,'road-profiles.json'),profile);
const report={schema:'nyc-surveyed-ground-candidate.v1',sourceArtifact:16132741457,sourceLatticeSHA256:receipt.mosaicSamplesSHA256,verticalDatum:'NAVD88',spacing:step,recordBytes:36,coordinates:'world-metres-float32-xyz',triangleCount:count,tiles:rows,roadProfiles:roads.length,roadProfileSHA256:sha(profile),samplingErrorMeters:{max:errorMax,rmse:Math.sqrt(errorSq/errorN),samples:errorN},status:'candidate-not-active'};
await writeFile(resolve(output,'mesh-index.json'),JSON.stringify(report));
console.log(JSON.stringify({...report,tiles:rows.length}));
