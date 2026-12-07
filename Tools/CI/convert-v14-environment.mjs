import {readFile,writeFile,mkdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import path from 'node:path';
import * as THREE from 'three';
import {MeshoptDecoder} from 'three/addons/libs/meshopt_decoder.module.js';
const [src,out]=process.argv.slice(2);
const check=(v,msg)=>{if(!v)throw Error(msg)};
const hash=b=>createHash('sha256').update(b).digest('hex');
const safe=p=>typeof p==='string' && /^[a-zA-Z0-9_.-]+(?:\/[a-zA-Z0-9_.-]+)*$/.test(p)&&!p.split('/').some(x=>x==='.'||x==='..');
const source=JSON.parse(await readFile(path.join(src,'SOURCE.json'),'utf8'));
check(source.schema===1&&source.entries.length===38,'source inventory');
await MeshoptDecoder.ready;await mkdir(out,{recursive:true});
const catalog=[];
for(const entry of source.entries){
 const folder=path.join(src,entry.key),target=path.join(out,entry.key);
 await mkdir(target,{recursive:true});
 const raw=await readFile(path.join(folder,entry.model));let g,bin;
 if(entry.model.endsWith('.glb')){
  check(raw.length>=28&&raw.toString('ascii',0,4)==='glTF'&&raw.readUInt32LE(4)===2&&raw.readUInt32LE(8)===raw.length,'GLB header');
  const n=raw.readUInt32LE(12);check(n>0&&20+n+8<=raw.length&&raw.readUInt32LE(16)===0x4e4f534a,'JSON chunk');
  g=JSON.parse(raw.subarray(20,20+n));const off=20+n;
  check(raw.readUInt32LE(off+4)===0x004e4942&&off+8+raw.readUInt32LE(off)===raw.length,'BIN chunk');
  bin=raw.subarray(off+8);
 }else g=JSON.parse(raw);
 check(g.asset?.version==='2.0'&&Array.isArray(g.scenes)&&Array.isArray(g.nodes)&&Array.isArray(g.meshes),'glTF');
 const buffers=await Promise.all(g.buffers.map(async (b,i)=>{
  check(Number.isInteger(b.byteLength)&&b.byteLength>0&&b.byteLength<=128*1024*1024,'buffer extent');
  if(b.uri){check(safe(b.uri),'buffer URI');const x=await readFile(path.join(folder,b.uri));check(x.length===b.byteLength,'buffer length');return x;}
  if(i===0&&bin){check(bin.length>=b.byteLength&&bin.length-b.byteLength<=3,'GLB padding');return bin;}
  // Meshopt fallback-only buffers need not be materialized.
  return null;
 }));
 const views=g.bufferViews.map(v=>{
  const e=v.extensions?.EXT_meshopt_compression;
  if(e){
   const b=buffers[e.buffer],off=e.byteOffset??0,size=e.count*e.byteStride;
   check(b&&size===v.byteLength&&size>0&&size<=64*1024*1024&&off>=0&&off+e.byteLength<=b.length,'meshopt extent');
   const result=Buffer.alloc(size);MeshoptDecoder.decodeGltfBuffer(result,e.count,e.byteStride,b.subarray(off,off+e.byteLength),e.mode,e.filter??'NONE');return result;
  }
  const b=buffers[v.buffer],off=v.byteOffset??0;
  check(b&&off>=0&&v.byteLength>0&&off+v.byteLength<=b.length,'view extent');
  return b.subarray(off,off+v.byteLength);
 });
 const formats={5120:[1,'readInt8',127],5121:[1,'readUInt8',255],5122:[2,'readInt16LE',32767],5123:[2,'readUInt16LE',65535],5125:[4,'readUInt32LE',4294967295],5126:[4,'readFloatLE',1]};
 function accessor(index,type){
  const a=g.accessors[index],count=({SCALAR:1,VEC2:2,VEC3:3})[type],f=formats[a.componentType],v=g.bufferViews[a.bufferView],b=views[a.bufferView];
  check(a.type===type&&!a.sparse&&f&&v&&b&&a.count>0&&a.count<=2000000,'accessor format');
  const off=a.byteOffset??0,stride=v.byteStride??count*f[0];
  check(stride>=count*f[0]&&off>=0&&off+(a.count-1)*stride+count*f[0]<=b.length,'accessor bounds');
  return {count:a.count,get(j,k){check(Number.isInteger(j)&&j>=0&&j<a.count&&k>=0&&k<count,'index bounds');let x=b[f[1]](off+j*stride+k*f[0]);if(a.normalized&&a.componentType!==5126)x=Math.max(-1,x/f[2]);check(Number.isFinite(x),'finite accessor');return x;}};
 }
 const images=[];
 for(const [i,img] of (g.images??[]).entries()){
  let data,mime=img.mimeType??'';
  if(img.bufferView!==undefined){data=views[img.bufferView];check(data,'image view');}
  else{check(safe(img.uri),'image URI');data=await readFile(path.join(folder,img.uri));if(!mime)mime=img.uri.endsWith('.jpg')?'image/jpeg':img.uri.endsWith('.png')?'image/png':img.uri.endsWith('.ktx2')?'image/ktx2':'';}
  const ext=({'image/jpeg':'jpg','image/png':'png','image/ktx2':'ktx2','image/webp':'webp'})[mime];
  check(ext&&data.length>0&&data.length<=64*1024*1024,'image format '+mime);
  const file='image-'+i+'.'+ext;await writeFile(path.join(target,file),data);
  images.push({index:i,path:file,mime,bytes:data.length,sha256:hash(data)});
 }
 // Preserve all source sampler/material attributes, including KHR extensions.
 const textures=g.textures??[],materials=g.materials??[];
 for(const t of textures){const i=t.extensions?.KHR_texture_basisu?.source??t.source;check(Number.isInteger(i)&&i>=0&&i<images.length,'texture image');}
 const chunks=[],parts=[],bounds=new THREE.Box3();let vertices=0;
 const q=new THREE.Vector3(),normal=new THREE.Vector3();
 function visit(index,parent,ancestors){
  check(!ancestors.has(index)&&g.nodes[index],'node cycle/index');
  const n=g.nodes[index],next=new Set([...ancestors,index]);
  const local=n.matrix?new THREE.Matrix4().fromArray(n.matrix):new THREE.Matrix4().compose(new THREE.Vector3(...(n.translation??[0,0,0])),new THREE.Quaternion(...(n.rotation??[0,0,0,1])),new THREE.Vector3(...(n.scale??[1,1,1])));
  const world=parent.clone().multiply(local),normalMatrix=new THREE.Matrix3().getNormalMatrix(world),mirror=world.determinant()<0;
  check(world.elements.every(Number.isFinite),'transform');
  if(n.mesh!==undefined)for(const p of g.meshes[n.mesh].primitives){
   check((p.mode??4)===4&&!p.targets,'static triangle mesh');
   const pos=accessor(p.attributes.POSITION,'VEC3'),idx=p.indices===undefined?null:accessor(p.indices,'SCALAR');
   const nor=p.attributes.NORMAL===undefined?null:accessor(p.attributes.NORMAL,'VEC3'),uv=p.attributes.TEXCOORD_0===undefined?null:accessor(p.attributes.TEXCOORD_0,'VEC2');
   check(!nor||nor.count===pos.count,'normal coverage');check(!uv||uv.count===pos.count,'UV coverage');
   const count=idx?.count??pos.count;check(count%3===0&&vertices+count<=3000000,'vertex cap');
   check(p.material===undefined||Number.isInteger(p.material)&&p.material>=0&&p.material<materials.length,'material index');
   const data=Buffer.alloc(count*32),box=new THREE.Box3();
   for(let j=0;j<count;j+=3){
    const indices=[0,1,2].map(k=>{const v=j+(mirror&&k>0?3-k:k);return idx?idx.get(v,0):v;});
    const points=indices.map(i=>new THREE.Vector3(pos.get(i,0),pos.get(i,1),pos.get(i,2)).applyMatrix4(world));
    const face=points[1].clone().sub(points[0]).cross(points[2].clone().sub(points[0])).normalize();
    for(let k=0;k<3;k++){
     const i=indices[k];q.copy(points[k]);normal.copy(nor?new THREE.Vector3(nor.get(i,0),nor.get(i,1),nor.get(i,2)).applyMatrix3(normalMatrix).normalize():face);
     const v=[...q.toArray(),...normal.toArray(),uv?uv.get(i,0):0,uv?uv.get(i,1):0];
     check(v.every(Number.isFinite)&&q.toArray().every(x=>Math.abs(x)<10000),'vertex finite/bounds');
     box.expandByPoint(q);bounds.expandByPoint(q);for(let c=0;c<8;c++)data.writeFloatLE(v[c],(j+k)*32+c*4);
    }
   }
   parts.push({node:index,name:n.name??null,material:p.material??null,firstVertex:vertices,vertexCount:count,bounds:[box.min.toArray(),box.max.toArray()],hasUV:!!uv,hasNormals:!!nor});
   vertices+=count;chunks.push(data);
  }
  for(const c of n.children??[])visit(c,world,next);
 }
 for(const index of g.scenes[g.scene??0].nodes)visit(index,new THREE.Matrix4(),new Set());
 check(vertices>0&&parts.length>0&&parts.length<=10000,'geometry coverage');
 const geometry=Buffer.concat(chunks);check(geometry.length===vertices*32,'geometry stride');
 await writeFile(path.join(target,'geometry.meshbin'),geometry);
 // Keep original external texture variants even if not referenced by default glTF material.
 const variants=[];
 for(const file of entry.files){
  if(!/\.(jpg|png|ktx2|webp)$/.test(file.path))continue;
  const rel=path.posix.relative(path.posix.dirname(entry.files.find(x=>x.path.endsWith('/'+entry.model)||x.path===entry.model).path),file.path);
  check(safe(rel),'variant path');const data=await readFile(path.join(folder,rel));
  check(hash(data)===file.sha256,'variant hash');
  const existing=images.find(x=>x.sha256===file.sha256);
  if(existing){variants.push({source:rel,path:existing.path,sha256:file.sha256,bytes:data.length});continue;}
  const dest='variant-'+variants.length+path.extname(rel);await writeFile(path.join(target,dest),data);variants.push({source:rel,path:dest,sha256:file.sha256,bytes:data.length});
 }
 const row={schema:1,id:entry.id,lod:entry.lod,category:entry.category,source:entry.source,author:entry.author,license:entry.license,sourceSHA256:hash(raw),geometry:{path:'geometry.meshbin',stride:32,layout:['position:f32x3','normal:f32x3','uv0:f32x2'],vertices,triangles:vertices/3,bytes:geometry.length,sha256:hash(geometry)},bounds:[bounds.min.toArray(),bounds.max.toArray()],parts,images,textures,materials,samplers:g.samplers??[],variants,extensionsUsed:g.extensionsUsed??[],integration:'converted; scene placement, collision and native material binding pending'};
 const metadata=Buffer.from(JSON.stringify(row,null,2)+'\n');await writeFile(path.join(target,'MODEL.json'),metadata);
 catalog.push({id:entry.id,lod:entry.lod,key:entry.key,category:entry.category,triangles:vertices/3,bounds:row.bounds,parts:parts.length,images:images.length,geometryBytes:geometry.length,manifestSHA256:hash(metadata)});
 console.log('V14_ENVIRONMENT_MODEL',JSON.stringify(catalog.at(-1)));
}
await writeFile(path.join(out,'CATALOG.json'),JSON.stringify({schema:1,models:catalog},null,2)+'\n');
console.log('V14_ENVIRONMENT_CONVERT PASS',catalog.length,catalog.reduce((a,x)=>a+x.triangles,0));
