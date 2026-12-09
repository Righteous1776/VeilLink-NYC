// Offline indexed mesh conversion; source node transforms and materials retained.
import {readFile,writeFile,mkdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import path from 'node:path';
import {MeshoptDecoder} from 'three/addons/libs/meshopt_decoder.module.js';
const [root,out,profile='transport']=process.argv.slice(2);
if(!['transport','scenes'].includes(profile))throw Error('conversion profile');
const expected=profile==='scenes'?{records:38,models:18}:{records:28,models:10};
checkArgs();
function checkArgs(){if(!root||!out||path.resolve(root)===path.resolve(out))throw Error('source/output arguments');}
const sha=b=>createHash('sha256').update(b).digest('hex');
const check=(v,m)=>{if(!v)throw Error(m)};
const load=async p=>JSON.parse(await readFile(path.join(root,p),'utf8'));
const lock=await load('SOURCE_LOCK.json');
const selection={entries:lock.archives.flatMap(a=>a.assets).map(a=>({id:a.id,tier:'A',category:'vehicle',files:a.variants.map(v=>({...v,path:a.id+'/lod'+v.lod+'.glb'}))}))};
await MeshoptDecoder.ready;
await mkdir(out,{recursive:false});
const records=[],textureFiles=new Map(),MAX=64*1024*1024;
const types={5120:[1,'readInt8',127],5121:[1,'readUInt8',255],5122:[2,'readInt16LE',32767],5123:[2,'readUInt16LE',65535],5125:[4,'readUInt32LE',4294967295],5126:[4,'readFloatLE',1]};
const dims={SCALAR:1,VEC2:2,VEC3:3,VEC4:4};
for(const entry of selection.entries.filter(x=>x.tier==='A'&&x.category==='vehicle')){
 for(const chosen of entry.files){
  const evidence=chosen;
  check(evidence&&chosen.sha256===evidence.sha256&&/^[-a-z]+\/lod[012]\.glb$/.test(chosen.path),'selection mismatch');
  const raw=await readFile(path.join(root,chosen.path));
  check(raw.length===chosen.bytes&&sha(raw)===chosen.sha256,'source checksum '+chosen.path);
  check(raw.toString('ascii',0,4)==='glTF'&&raw.readUInt32LE(4)===2&&raw.readUInt32LE(8)===raw.length,'GLB header');
  const jl=raw.readUInt32LE(12),g=JSON.parse(raw.subarray(20,20+jl).toString('utf8')),bin=raw.subarray(28+jl);
  const decoded=[];let decodedSize=0;
  for(const v of g.bufferViews??[]){
   const e=v.extensions?.EXT_meshopt_compression;
   if(e){
    const off=e.byteOffset??0,n=e.byteLength,size=e.count*e.byteStride;
    check([off,n,size,e.count,e.byteStride].every(Number.isSafeInteger)&&e.buffer===0&&off>=0&&n>0&&off+n<=bin.length&&size===v.byteLength&&size>0&&decodedSize+size<=MAX,'meshopt extent');
    const b=Buffer.alloc(size);MeshoptDecoder.decodeGltfBuffer(b,e.count,e.byteStride,bin.subarray(off,off+n),e.mode,e.filter??'NONE');
    decoded.push(b);decodedSize+=size;
   }else{
    const off=v.byteOffset??0,n=v.byteLength;
    check(v.buffer===0&&Number.isSafeInteger(off)&&Number.isSafeInteger(n)&&off>=0&&n>=0&&off+n<=bin.length,'buffer extent');
    decoded.push(bin.subarray(off,off+n));
   }
  }
  const chunks=[],streams=[],cache=new Map();let bytes=0;
  function accessor(i,index=false){
   const key=i+':'+index;if(cache.has(key))return cache.get(key);
   const a=g.accessors[i],c=types[a?.componentType],d=dims[a?.type];
   check(a&&c&&d&&!a.sparse&&Number.isSafeInteger(a.count)&&a.count>0&&a.count<=3000000,'unsupported accessor');
   const v=g.bufferViews[a.bufferView],b=decoded[a.bufferView],off=a.byteOffset??0,stride=v.byteStride??c[0]*d;
   check(b&&Number.isSafeInteger(off)&&off>=0&&stride>=c[0]*d&&off+(a.count-1)*stride+c[0]*d<=b.length,'accessor extent');
   if(index)check(d===1&&[5121,5123,5125].includes(a.componentType)&&!a.normalized,'index format');
   const arr=Buffer.alloc(a.count*d*4),lo=Array(d).fill(Infinity),hi=Array(d).fill(-Infinity);
   for(let n=0;n<a.count;n++)for(let k=0;k<d;k++){
    let x=b[c[1]](off+n*stride+k*c[0]);if(a.normalized&&a.componentType!==5126)x=Math.max(-1,x/c[2]);
    check(Number.isFinite(x),'nonfinite attribute');
    if(index)arr.writeUInt32LE(x,(n*d+k)*4);else arr.writeFloatLE(x,(n*d+k)*4);
    lo[k]=Math.min(lo[k],x);hi[k]=Math.max(hi[k],x);
   }
   check(bytes+arr.length<=MAX,'geometry cap');
   const id=streams.length;streams.push({sourceAccessor:i,format:index?'uint32':'float32',components:d,count:a.count,offset:bytes,bytes:arr.length,min:lo,max:hi,sourceComponent:a.componentType,sourceNormalized:!!a.normalized});
   chunks.push(arr);bytes+=arr.length;cache.set(key,id);return id;
  }
  const meshes=g.meshes.map(m=>({name:m.name??'',primitives:m.primitives.map(p=>{
   check((p.mode??4)===4&&!p.targets&&p.attributes.POSITION!==undefined,'unsupported primitive');
   const attributes=Object.fromEntries(Object.entries(p.attributes).map(([k,i])=>[k,accessor(i)]));
   const count=streams[attributes.POSITION].count;
   check(Object.values(attributes).every(i=>streams[i].count===count),'attribute count mismatch');
   const idx=p.indices===undefined?null:accessor(p.indices,true),indexCount=idx===null?count:streams[idx].count;
   check(indexCount%3===0&&(idx===null||streams[idx].max[0]<count),'index out of bounds');
   if(p.material!==undefined)check(p.material>=0&&p.material<(g.materials??[]).length,'material index');
   return {attributes,index:idx,vertexCount:count,indexCount,triangles:indexCount/3,material:p.material??null};
  })}));
  const nodes=g.nodes.map(n=>{
   check(n.skin===undefined&&!n.weights,'unsupported skin/morph');
   for(const k of ['matrix','translation','rotation','scale'])if(n[k])check(n[k].every(Number.isFinite),'nonfinite transform');
   return Object.fromEntries(['name','mesh','children','matrix','translation','rotation','scale','extras'].filter(k=>n[k]!==undefined).map(k=>[k,n[k]]));
  });
  function walk(i,ancestors){
   check(Number.isInteger(i)&&i>=0&&i<nodes.length&&!ancestors.has(i),'scene tree');
   const n=nodes[i],a=new Set([...ancestors,i]);
   return (n.mesh===undefined?0:meshes[n.mesh].primitives.reduce((s,p)=>s+p.triangles,0))+(n.children??[]).reduce((s,k)=>s+walk(k,a),0);
  }
  const scene=g.scenes[g.scene??0],triangles=scene.nodes.reduce((s,n)=>s+walk(n,new Set()),0);
  check(triangles>0&&triangles<=1000000&&meshes.length===evidence.meshCount&&(g.materials??[]).length===evidence.materialCount&&(g.images??[]).length===evidence.embeddedImageCount,'source catalogue mismatch '+chosen.path);
  const images=[];
  for(const im of g.images??[]){
   check(im.uri===undefined&&Number.isInteger(im.bufferView),'nonembedded image');
   const b=decoded[im.bufferView],hash=sha(b),ext={'image/ktx2':'ktx2','image/png':'png','image/jpeg':'jpg','image/webp':'webp'}[im.mimeType];
   check(ext,'image format');
   const name='textures/'+hash+'.'+ext;
   if(!textureFiles.has(hash)){await mkdir(path.join(out,'textures'),{recursive:true});await writeFile(path.join(out,name),b);textureFiles.set(hash,{path:name,bytes:b.length,sha256:hash,mimeType:im.mimeType})}
   images.push({name:im.name??'',...textureFiles.get(hash),transcodeRequired:ext==='ktx2'});
  }
  const geometry=Buffer.concat(chunks,bytes),stem=chosen.path.replace('.glb','');
  await mkdir(path.dirname(path.join(out,stem)),{recursive:true});
  await writeFile(path.join(out,stem+'.meshbin'),geometry);
  const index={schema:'nyc-indexed-vehicle.v1',source:chosen.path,sourceSHA256:chosen.sha256,geometry:{path:path.basename(stem)+'.meshbin',bytes:geometry.length,sha256:sha(geometry)},triangles,streams,meshes,nodes,sceneRoots:scene.nodes,materials:g.materials??[],textures:g.textures??[],samplers:g.samplers??[],images,extensionsUsed:g.extensionsUsed??[],extensionsRequired:g.extensionsRequired??[],sourceUnits:'meters',sourceUp:'+Y',sourceForward:'+Z',runtimeIntegrated:false};
  const json=JSON.stringify(index,null,2)+'\n';await writeFile(path.join(out,stem+'.json'),json);
  const required=[];
  const nodeNames=nodes.map(n=>n.name??'');
  const authoredMotionCandidates=nodeNames.filter(n=>/wheel|door|bogie|axle|steer/i.test(n));
  records.push({id:entry.id,lod:evidence.lod,source:chosen.path,sourceBytes:raw.length,sourceSHA256:chosen.sha256,geometry:stem+'.meshbin',index:stem+'.json',geometryBytes:geometry.length,geometrySHA256:sha(geometry),indexSHA256:sha(Buffer.from(json)),triangles,requiredNodes:required,nodeNames,authoredMotionCandidates,textureRefs:images.length,streams:streams.length,materials:index.materials.length});
 }
}
check(records.length===expected.records&&new Set(records.map(r=>r.id)).size===expected.models,'incomplete conversion');
const textures=[...textureFiles.values()];
const report={schema:1,status:'indexed_geometry_converted_texture_transcode_pending',runtimeIntegrated:false,records,textures,totals:{sourceBytes:records.reduce((s,x)=>s+x.sourceBytes,0),geometryBytes:records.reduce((s,x)=>s+x.geometryBytes,0),uniqueTextureBytes:textures.reduce((s,x)=>s+x.bytes,0),uniqueTextures:textures.length,triangles:records.reduce((s,x)=>s+x.triangles,0)}};
await writeFile(path.join(out,'CONVERSION_MANIFEST.json'),JSON.stringify(report,null,2)+'\n');
console.log('V14_INDEXED_CONVERSION',JSON.stringify(report.totals));
