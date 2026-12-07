import {readFile,writeFile,mkdir,readdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import path from 'node:path';
import * as THREE from 'three';
import {MeshoptDecoder} from 'three/addons/libs/meshopt_decoder.module.js';
const [src,out]=process.argv.slice(2);
const check=(v,msg)=>{if(!v)throw Error(msg)};
const sha=b=>createHash('sha256').update(b).digest('hex');
await MeshoptDecoder.ready;await mkdir(out,{recursive:true});
const rows=[];
for(const id of ['fire-hydrant','street_lamp_01','modular_fire_escape','traffic-signal-mast']){
 const folder=path.join(src,id),files=await readdir(folder);
 const models=files.filter(n=>/\.(gltf|glb)$/.test(n));check(models.length===1,id+' model');
 const raw=await readFile(path.join(folder,models[0]));let g,buffers;
 if(models[0].endsWith('.glb')){
  check(raw.toString('ascii',0,4)==='glTF'&&raw.readUInt32LE(4)===2&&raw.readUInt32LE(8)===raw.length,'GLB');
  const n=raw.readUInt32LE(12);g=JSON.parse(raw.subarray(20,20+n));buffers=[raw.subarray(28+n)];
 }else{
  g=JSON.parse(raw);buffers=await Promise.all(g.buffers.map(async b=>{
   check(/^[a-zA-Z0-9_.-]+\.bin$/.test(b.uri),'buffer URI');const data=await readFile(path.join(folder,b.uri));check(data.length===b.byteLength,'buffer length');return data;
  }));
 }
 const decoded=g.bufferViews.map(v=>{
  const e=v.extensions?.EXT_meshopt_compression;
  if(e){const source=buffers[e.buffer],start=e.byteOffset??0,size=e.count*e.byteStride;check(size===v.byteLength&&size>0&&size<=64*1024*1024&&start+e.byteLength<=source.length,'meshopt bounds');const result=Buffer.alloc(size);MeshoptDecoder.decodeGltfBuffer(result,e.count,e.byteStride,source.subarray(start,start+e.byteLength),e.mode,e.filter??'NONE');return result;}
  const b=buffers[v.buffer],off=v.byteOffset??0;check(b&&off>=0&&off+v.byteLength<=b.length,'view bounds');return b.subarray(off,off+v.byteLength);
 });
 const formats={5120:[1,'readInt8',127],5121:[1,'readUInt8',255],5122:[2,'readInt16LE',32767],5123:[2,'readUInt16LE',65535],5125:[4,'readUInt32LE',4294967295],5126:[4,'readFloatLE',1]};
 function accessor(i,components){
  const a=g.accessors[i],f=formats[a.componentType],v=g.bufferViews[a.bufferView],b=decoded[a.bufferView],offset=a.byteOffset??0,stride=v.byteStride??components*f[0];check(!a.sparse&&a.count>0&&a.count<=1000000&&f&&offset+(a.count-1)*stride+components*f[0]<=b.length,'accessor bounds');
  return {count:a.count,get:(j,k)=>{check(j>=0&&j<a.count&&k<components,'index bounds');let x=b[f[1]](offset+j*stride+k*f[0]);if(a.normalized&&a.componentType!==5126)x=Math.max(-1,x/f[2]);check(Number.isFinite(x),'finite');return x;}};
 }
 const positions=[],tags=[],uvs=[],names=[],parts=[],box=new THREE.Box3();
 const textured=id==='fire-hydrant'||id==='street_lamp_01';
 const escape=id==='modular_fire_escape';
 const point=new THREE.Vector3();
 function walk(i,parent,ancestors){
  check(!ancestors.has(i),'node cycle');const n=g.nodes[i],next=new Set([...ancestors,i]);
  const local=n.matrix?new THREE.Matrix4().fromArray(n.matrix):new THREE.Matrix4().compose(new THREE.Vector3(...(n.translation??[0,0,0])),new THREE.Quaternion(...(n.rotation??[0,0,0,1])),new THREE.Vector3(...(n.scale??[1,1,1])));
  const world=parent.clone().multiply(local);if(n.name)names.push(n.name);
  if(n.mesh!==undefined)for(const p of g.meshes[n.mesh].primitives){
   check((p.mode??4)===4&&!p.targets,'triangles only');
   const a=accessor(p.attributes.POSITION,3),idx=p.indices===undefined?null:accessor(p.indices,1),count=idx?.count??a.count;
   const material=g.materials?.[p.material],glass=id==='street_lamp_01'&&(/glass|bulb|lens/i.test(material?.name??'')||material?.emissiveFactor?.some(x=>x>0));
   const uv=p.attributes.TEXCOORD_0===undefined?null:accessor(p.attributes.TEXCOORD_0,2);
   if(textured&&!glass)check(uv&&uv.count===a.count,'source UV missing '+id);
   check(count%3===0&&positions.length+count*3<=3000000,'triangle budget');
   const firstVertex=positions.length/3,partBox=new THREE.Box3();
   for(let j=0;j<count;j++){
    const k=idx?idx.get(j,0):j;check(Number.isInteger(k)&&k<a.count,'index');
    point.set(a.get(k,0),a.get(k,1),a.get(k,2)).applyMatrix4(world);check(point.toArray().every(Number.isFinite),'position');box.expandByPoint(point);partBox.expandByPoint(point);positions.push(point.x,point.y,point.z);tags.push(glass?1:0);
    if(textured||escape){const u=uv?uv.get(k,0):0,v=uv?uv.get(k,1):0;check(u>=-.01&&u<=1.01&&v>=-.01&&v<=1.01,'UV outside atlas '+id);uvs.push(Math.round(Math.max(0,Math.min(1,u))*2047),Math.round(Math.max(0,Math.min(1,v))*2047));}
   }
   if(escape||id==='traffic-signal-mast'){
    const texURI=t=>t===undefined?null:(g.images?.[g.textures?.[t.index]?.source]?.uri??null);
    parts.push({nodeIndex:i,nodeName:n.name??null,meshIndex:n.mesh,materialIndex:p.material??null,materialName:material?.name??null,firstVertex,vertexCount:count,bounds:[partBox.min.toArray(),partBox.max.toArray()],hasUV:!!uv,baseColor:material?.pbrMetallicRoughness?.baseColorFactor??[1,1,1,1],textures:{color:texURI(material?.pbrMetallicRoughness?.baseColorTexture),normal:texURI(material?.normalTexture),metalRough:texURI(material?.pbrMetallicRoughness?.metallicRoughnessTexture),occlusion:texURI(material?.occlusionTexture)}});
   }
  }
  for(const c of n.children??[])walk(c,world,next);
 }
 for(const i of g.scenes[g.scene??0].nodes)walk(i,new THREE.Matrix4(),new Set());
 const size=box.getSize(new THREE.Vector3()),center=box.getCenter(new THREE.Vector3());check(size.toArray().every(x=>x>0&&x<100)&&positions.length>0,'extent');
 // Hydrant: uniform fit in the existing sidewalk-clearance envelope.
 // Other models retain source scale, pending per-site fit and material binding.
 const scale=id==='fire-hydrant'?Math.min(.85/size.y,.52/size.x,.52/size.z):id==='street_lamp_01'?Math.min(3.84/size.y,.8/size.x,.8/size.z):1;
 const mesh=Buffer.alloc(positions.length/3*16);
 for(let i=0;i<positions.length/3;i++){
  const p=positions.slice(i*3,i*3+3);
  if(id==='fire-hydrant'){p[0]=(p[0]-center.x)*scale;p[1]=(p[1]-box.min.y)*scale-.425;p[2]=(p[2]-center.z)*scale;}
  if(id==='street_lamp_01'){p[0]=(p[0]-center.x)*scale;p[1]=(p[1]-box.min.y)*scale;p[2]=(p[2]-center.z)*scale;}
  for(let k=0;k<3;k++)mesh.writeFloatLE(p[k],i*16+k*4);
  mesh.writeFloatLE(textured||escape?uvs[i*2]+uvs[i*2+1]*2048+tags[i]*4194304:tags[i],i*16+12);
 }
 const name=id+'.meshbin';await writeFile(path.join(out,name),mesh);
 const textureFiles=[];
 if(textured){
  const textureRoot=path.join(out,id);await mkdir(textureRoot,{recursive:true});
  const roles=id==='fire-hydrant'?['diff','nor_gl','arm','aged_diff','aged_nor_gl','aged_arm']:['diff','nor_gl','arm'];
  for(const role of roles){
   const aged=role.startsWith('aged_');
   const file=(await readdir(path.join(folder,'textures'))).find(n=>n.endsWith('_'+role+'_1k.jpg')&&n.includes('_aged_')===aged);check(file,'source texture '+role);
   const data=await readFile(path.join(folder,'textures',file));await writeFile(path.join(textureRoot,file),data);
   textureFiles.push({path:id+'/'+file,sha256:sha(data),bytes:data.length,role});
  }
 }
 if(escape){
  const textureRoot=path.join(out,id);await mkdir(textureRoot,{recursive:true});
  for(const set of ['01','02'])for(const role of ['diff','nor_gl','arm']){
   const file='modular_fire_escape_'+set+'_'+role+'_1k.jpg';
   const data=await readFile(path.join(folder,'textures',file));await writeFile(path.join(textureRoot,file),data);
   textureFiles.push({path:id+'/'+file,sha256:sha(data),bytes:data.length,role:set+'_'+role});
  }
 }
 if(parts.length){
  let covered=0;for(const part of parts){check(part.firstVertex===covered&&part.vertexCount>0&&part.vertexCount%3===0,'primitive span');covered+=part.vertexCount;}
  check(covered===mesh.length/16,'primitive coverage');
  console.log('V14_INFRASTRUCTURE_COMPONENTS',JSON.stringify({id,parts}));
 }
 if(id==='traffic-signal-mast'){
  // Fit one real source head's three independently named lenses to the
  // existing double-sided 12-inch fixture, preserving every junction pose.
  const lens=[];
  for(const [label,y] of [['red',.36],['amber',0],['green',-.36]]){
   const part=parts.find(p=>p.nodeName==='lamp_1_'+label);
   check(part&&part.vertexCount===114,'source signal lens '+label);
   const [lo,hi]=part.bounds,c=lo.map((v,i)=>(v+hi[i])/2);
   const scale=.29/Math.max(hi[0]-lo[0],hi[1]-lo[1]);
   check(Number.isFinite(scale)&&scale>0&&hi[2]-lo[2]<.05,'source lens extent');
   for(const side of [1,-1])for(let j=part.firstVertex;j<part.firstVertex+part.vertexCount;j++){
    const x=(positions[j*3]-c[0])*scale,dy=(positions[j*3+1]-c[1])*scale;
    const z=.153+(positions[j*3+2]-hi[2])*scale;
    check(Math.abs(x)<=.146&&Math.abs(dy)<=.146&&z>=.13&&z<=.154,'fitted signal lens');
    lens.push(side*x,dy+y,side*z,0);
   }
  }
  const bin=Buffer.alloc(lens.length*4);lens.forEach((v,i)=>bin.writeFloatLE(v,i*4));
  await writeFile(path.join(out,'traffic-signal-lenses.meshbin'),bin);
  rows.push({id:'traffic-signal-lenses',path:'traffic-signal-lenses.meshbin',bytes:bin.length,sha256:sha(bin),vertices:bin.length/16,triangles:bin.length/48,fitSize:[.29,1.01,.306],sourceSHA256:sha(raw),uvEncoding:'none',textureFiles:[],emissiveTriangles:0,materialStatus:'source lens geometry; existing authoritative traffic phase'});
 }
 rows.push({id,path:name,bytes:mesh.length,sha256:sha(mesh),vertices:mesh.length/16,triangles:mesh.length/48,sourceBounds:[box.min.toArray(),box.max.toArray()],fitScale:scale,fitSize:size.multiplyScalar(scale).toArray(),nodeNames:names,emissiveTriangles:tags.reduce((a,b)=>a+b,0)/3,sourceSHA256:sha(raw),uvEncoding:textured||escape?'uv11x2-emission-bit22':'none',textureFiles,parts,materialStatus:textured?'source diffuse/normal/ARM atlas':escape?'two source PBR sets and primitive ranges; pending site mapping':'geometry and primitive ranges; pending site mapping'});
}
await writeFile(path.join(out,'INFRASTRUCTURE.json'),JSON.stringify({schema:1,rows},null,2)+'\n');
console.log('V14_INFRASTRUCTURE_GEOMETRY PASS',JSON.stringify(rows.map(({id,triangles,fitSize})=>({id,triangles,fitSize}))));
