import {readFile,writeFile,mkdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import path from 'node:path';
import {Matrix4,Vector3,Quaternion,Vector4} from 'three';
import {MeshoptDecoder} from 'three/addons/libs/meshopt_decoder.module.js';
const [root,out]=process.argv.slice(2);
const lock=JSON.parse(await readFile(new URL('./v15-scenes-lock.json',import.meta.url)));
const variants=lock.archives.flatMap(x=>x.assets).filter(x=>x.path.startsWith('casual-walker/'));
const check=(ok,msg)=>{if(!ok)throw Error(msg)};
const sha=b=>createHash('sha256').update(b).digest('hex');
const limits={nodes:512,joints:128,vertices:200000,frames:1024,bytes:48*1024*1024};
const names=['idle','look_around','walk','wave'];
const dimensions={SCALAR:1,VEC2:2,VEC3:3,VEC4:4,MAT4:16};
const types={5120:[1,'readInt8',127],5121:[1,'readUInt8',255],5122:[2,'readInt16LE',32767],5123:[2,'readUInt16LE',65535],5125:[4,'readUInt32LE',4294967295],5126:[4,'readFloatLE',1]};
await MeshoptDecoder.ready;
check(variants.length===3,'three source LODs required');
await mkdir(out,{recursive:false});await mkdir(path.join(out,'textures'));
const textures=new Map(),records=[],rigRecords=[];
for(const source of variants.sort((a,b)=>a.lod-b.lod)){
 const raw=await readFile(path.join(root,source.path));
 check(raw.length===source.bytes&&sha(raw)===source.sha256,'source pin');
 check(raw.toString('ascii',0,4)==='glTF'&&raw.readUInt32LE(4)===2&&raw.readUInt32LE(8)===raw.length,'GLB');
 const jl=raw.readUInt32LE(12),g=JSON.parse(raw.subarray(20,20+jl)),bin=raw.subarray(28+jl);
 check(g.nodes.length<=limits.nodes&&g.skins.length===1&&g.meshes.length===1&&g.animations.length===4,'rig source');
 let total=0;
 const views=g.bufferViews.map(v=>{
  const e=v.extensions?.EXT_meshopt_compression,off=e?.byteOffset??v.byteOffset??0,n=e?.byteLength??v.byteLength;
  check((e?.buffer??v.buffer)===0&&off>=0&&n>0&&off+n<=bin.length,'buffer extent');
  if(!e)return bin.subarray(off,off+n);
  const size=e.count*e.byteStride;
  check(size===v.byteLength&&size>0&&(total+=size)<=limits.bytes,'decoded cap');
  const b=Buffer.alloc(size);MeshoptDecoder.decodeGltfBuffer(b,e.count,e.byteStride,bin.subarray(off,off+n),e.mode,e.filter??'NONE');return b;
 });
 const cache=new Map();
 function accessor(id){
  if(cache.has(id))return cache.get(id);
  const a=g.accessors[id],t=types[a?.componentType],d=dimensions[a?.type];
  check(a&&t&&d&&!a.sparse&&a.count>0&&a.count<=1000000,'accessor');
  const b=views[a.bufferView],off=a.byteOffset??0,stride=g.bufferViews[a.bufferView].byteStride??d*t[0];
  check(b&&off>=0&&stride>=d*t[0]&&off+(a.count-1)*stride+d*t[0]<=b.length,'accessor extent');
  const result=Array.from({length:a.count},(_,i)=>Array.from({length:d},(_,k)=>{
    const v=b[t[1]](off+i*stride+k*t[0]);const x=a.normalized&&a.componentType!==5126?Math.max(-1,v/t[2]):v;
    check(Number.isFinite(x),'nonfinite accessor');return x;
  }));
  cache.set(id,result);return result;
 }
 const skin=g.skins[0],jointCount=skin.joints.length;
 check(jointCount>0&&jointCount<=limits.joints&&new Set(skin.joints).size===jointCount,'joint count');
 const meshNodes=g.nodes.map((n,i)=>({n,i})).filter(x=>x.n.mesh!==undefined);
 check(meshNodes.length===1&&meshNodes[0].n.skin===0,'skinned mesh node');
 const inverse=accessor(skin.inverseBindMatrices).map(x=>new Matrix4().fromArray(x));
 check(inverse.length===jointCount,'inverse binds');
 const parent=new Map();
 g.nodes.forEach((n,i)=>(n.children??[]).forEach(c=>{check(Number.isInteger(c)&&c>=0&&c<g.nodes.length&&!parent.has(c),'node hierarchy');parent.set(c,i)}));
 const rest=g.nodes.map(n=>{
  const t=new Vector3(),q=new Quaternion(),s=new Vector3(1,1,1);
  if(n.matrix)new Matrix4().fromArray(n.matrix).decompose(t,q,s);
  else{t.fromArray(n.translation??[0,0,0]);q.fromArray(n.rotation??[0,0,0,1]);s.fromArray(n.scale??[1,1,1]);}
  check([...t,...q,...s].every(Number.isFinite),'node transform');return {t,q:q.normalize(),s};
 });
 function world(pose){
  const result=[],visiting=new Set();
  function at(i){
   if(result[i])return result[i];check(!visiting.has(i),'hierarchy cycle');visiting.add(i);
   const p=pose[i],m=new Matrix4().compose(p.t,p.q,p.s);
   if(parent.has(i))m.premultiply(at(parent.get(i)));
   visiting.delete(i);return result[i]=m;
  }
  g.nodes.forEach((_,i)=>at(i));return result;
 }
 const sourcePrimitives=g.meshes[0].primitives;
 check(sourcePrimitives.length===1,'single source material primitive');
 const p=sourcePrimitives[0],a=p.attributes;
 check((p.mode??4)===4&&!p.targets&&a.POSITION!==undefined&&a.NORMAL!==undefined&&a.TEXCOORD_0!==undefined&&a.JOINTS_0!==undefined&&a.WEIGHTS_0!==undefined&&!a.JOINTS_1,'skin ABI');
 const pos=accessor(a.POSITION),normal=accessor(a.NORMAL),uv=accessor(a.TEXCOORD_0),joints=accessor(a.JOINTS_0),weights=accessor(a.WEIGHTS_0);
 check(pos.length<=limits.vertices&&[normal,uv,joints,weights].every(x=>x.length===pos.length),'vertex count');
 const mesh=Buffer.alloc(pos.length*64);
 for(let i=0;i<pos.length;i++){
  check(joints[i].length===4&&joints[i].every(x=>Number.isInteger(x)&&x>=0&&x<jointCount),'joint index');
  const sum=weights[i].reduce((x,y)=>x+y,0);
  check(sum>0&&weights[i].every(x=>x>=0&&x<=1.001),'skin weights');
  const v=[...pos[i],uv[i][0],...normal[i],uv[i][1],...joints[i],...weights[i].map(x=>x/sum)];
  check(v.length===16&&v.every(Number.isFinite),'vertex ABI');
  v.forEach((x,k)=>mesh.writeFloatLE(x,i*64+k*4));
 }
 const ids=p.indices===undefined?pos.map((_,i)=>i):accessor(p.indices).map(x=>x[0]);
 check(ids.length%3===0&&ids.length<=600000&&ids.every(x=>Number.isInteger(x)&&x>=0&&x<pos.length),'index ABI');
 const index=Buffer.alloc(ids.length*4);ids.forEach((x,i)=>index.writeUInt32LE(x,i*4));
 function sample(channel,time){
  const ts=channel.times,v=channel.values;
  if(time<=ts[0])return v[0];
  if(time>=ts.at(-1))return v.at(-1);
  let lo=0,hi=ts.length-1;
  while(hi-lo>1){const mid=(hi+lo)>>1;if(ts[mid]<=time)lo=mid;else hi=mid}
  if(channel.interpolation==='STEP')return v[lo];
  const f=(time-ts[lo])/(ts[hi]-ts[lo]);
  if(channel.path==='rotation')return new Quaternion().fromArray(v[lo]).slerp(new Quaternion().fromArray(v[hi]),f).normalize().toArray();
  return v[lo].map((x,k)=>x+(v[hi][k]-x)*f);
 }
 const clips=[],palettes=[],localFrames=[],rigClips=[];
 let frames=0;
 for(const name of names){
  const anim=g.animations.find(x=>x.name===name);check(anim,'missing clip '+name);
  const channels=anim.channels.map(c=>{
   const s=anim.samplers[c.sampler],times=accessor(s.input).map(x=>x[0]),values=accessor(s.output),kind=c.target.path,interpolation=s.interpolation??'LINEAR';
   check(['translation','rotation','scale'].includes(kind)&&['LINEAR','STEP'].includes(interpolation)&&Number.isInteger(c.target.node)&&rest[c.target.node]&&times.length===values.length&&times.every((t,i)=>t>=0&&(i===0||t>times[i-1])),'animation channel '+name);
   check(values.every(x=>x.length===(kind==='rotation'?4:3)),'channel dimensions');
   return {node:c.target.node,path:kind,times,values,interpolation};
  });
  const duration=Math.max(...channels.map(c=>c.times.at(-1)));
  check(duration>0&&duration<=20,'duration '+name);
  const count=Math.max(2,Math.ceil(duration*24)+1);
  check(frames+count<=limits.frames,'animation frame cap');
  clips.push({name,start:frames,count,duration});
  rigClips.push({name,start:frames,count,duration,channels:[...new Set(channels.map(c=>c.node))].sort((a,b)=>a-b)});
  frames+=count;
  for(let f=0;f<count;f++){
   const pose=rest.map(p=>({t:p.t.clone(),q:p.q.clone(),s:p.s.clone()})),time=duration*f/(count-1);
   for(const c of channels){const v=sample(c,time),node=pose[c.node];if(c.path==='rotation')node.q.fromArray(v).normalize();else if(c.path==='translation')node.t.fromArray(v);else node.s.fromArray(v);}
   // Preserve sampled local transforms as well as the existing skin matrices.
   // Matrix interpolation remains the old renderer ABI; this sidecar enables
   // reviewed rotation retargeting and independent reconstruction audits.
   const local=Buffer.alloc(pose.length*40);
   pose.forEach((node,i)=>{
    const values=[...node.t,...node.q,...node.s];
    check(values.length===10&&values.every(Number.isFinite)&&
       node.s.toArray().every(x=>x>=0.0001&&x<=1000),'local TRS');
    values.forEach((x,k)=>local.writeFloatLE(x,i*40+k*4));
   });
   localFrames.push(local);
   const w=world(pose),data=Buffer.alloc(jointCount*64);
   skin.joints.forEach((n,i)=>{
    const m=w[n].clone().multiply(inverse[i]);
    check(m.elements.every(x=>Number.isFinite(x)&&Math.abs(x)<=100000),'palette matrix');
    m.elements.forEach((x,k)=>data.writeFloatLE(x,i*64+k*4));
   });
   palettes.push(data);
  }
 }
 const palette=Buffer.concat(palettes);
 check(palette.length===frames*jointCount*64,'palette ABI');
 // Measure the source bind height using the exact first sampled palette.
 const low=[Infinity,Infinity,Infinity],high=[-Infinity,-Infinity,-Infinity];
 for(let i=0;i<pos.length;i++){
  const v=new Vector4(...pos[i],1),point=new Vector4(0,0,0,0),sum=weights[i].reduce((a,b)=>a+b,0);
  for(let k=0;k<4;k++){
   const m=new Matrix4().fromArray(Array.from({length:16},(_,j)=>palette.readFloatLE(joints[i][k]*64+j*4)));
   point.addScaledVector(v.clone().applyMatrix4(m),weights[i][k]/sum);
  }
  for(let k=0;k<3;k++){const x=point.getComponent(k);low[k]=Math.min(low[k],x);high[k]=Math.max(high[k],x);}
 }
 check(high[1]-low[1]>=0.5&&high[1]-low[1]<=3.5&&high.every((x,k)=>Number.isFinite(x)&&x-low[k]<=4),'source character bounds '+JSON.stringify({low,high}));
 // Measure animated support using the actual skinned mesh; no physics
 // changes. A bounded vertical presentation adjustment is applied at runtime.
 const floorSamples=[];
 for(let f=0;f<frames;f++){
  let bottom=Infinity;
  const y=new Float32Array(jointCount*4);
  for(let j=0;j<jointCount;j++)for(let k=0;k<4;k++)y[j*4+k]=palette.readFloatLE((f*jointCount+j)*64+(k*4+1)*4);
  for(let i=0;i<pos.length;i++){
   const [x,v,z]=pos[i],sum=weights[i].reduce((a,b)=>a+b,0);let height=0;
   for(let k=0;k<4;k++){
    const j=joints[i][k]*4,w=weights[i][k]/sum;
    height+=(y[j]*x+y[j+1]*v+y[j+2]*z+y[j+3])*w;
   }
   bottom=Math.min(bottom,height);
  }
  check(Number.isFinite(bottom)&&Math.abs(bottom)<=0.5,'animated floor extent '+bottom);
  floorSamples.push(bottom);
 }
 const material=g.materials[p.material??0],pbr=material.pbrMetallicRoughness??{};
 async function texture(binding,required=false){
  if(!binding){check(!required,'missing base texture');return null;}
  check((binding.texCoord??0)===0&&!binding.extensions,'material UV binding');
  const ref=g.textures[binding.index],img=g.images[ref.extensions?.KHR_texture_basisu?.source??ref.source];
  check(img.mimeType==='image/ktx2'&&img.uri===undefined,'embedded material texture');
  const image=views[img.bufferView],hash=sha(image),file='textures/'+hash+'.ktx2';
  if(!textures.has(hash)){await writeFile(path.join(out,file),image);textures.set(hash,{path:file,sha256:hash,bytes:image.length,mimeType:img.mimeType});}
  return hash;
 }
 const baseTexture=await texture(pbr.baseColorTexture,true),normalTexture=await texture(material.normalTexture),surfaceTexture=await texture(pbr.metallicRoughnessTexture);
 const roughness=pbr.roughnessFactor??1,metallic=pbr.metallicFactor??1,normalScale=material.normalTexture?.scale??1;
 check([roughness,metallic,normalScale].every(Number.isFinite),'material factors');
 const stem='lod'+source.lod;
 async function write(suffix,data){const name=stem+suffix;await writeFile(path.join(out,name),data);return {path:name,bytes:data.length,sha256:sha(data)};}
 const record={lod:source.lod,sourceSHA256:source.sha256,jointCount,frames,vertices:pos.length,indices:ids.length,clips,mesh:await write('.meshbin',mesh),index:await write('.indices',index),palette:await write('.palette',palette),baseTexture,normalTexture,surfaceTexture,roughness,metallic,normalScale,floorSamples,baseColor:pbr.baseColorFactor??[1,1,1,1],min:low,max:high};
 records.push(record);
 const local=Buffer.concat(localFrames);
 check(local.length===frames*g.nodes.length*40&&local.length<=16*1024*1024,'local pose ABI');
 function vector(v){return {x:v.x,y:v.y,z:v.z};}
 function quaternion(q){return {...vector(q),w:q.w};}
 const nodes=rest.map((n,i)=>({
  name:g.nodes[i].name??"",
  parent:parent.get(i)??null,
  rest:{translation:vector(n.t),rotation:quaternion(n.q),scale:vector(n.s)}
 }));
 check(nodes.every(n=>Buffer.byteLength(n.name)<=256&&!/[\x00-\x1f\x7f]/u.test(n.name)),'bounded source node names');
 rigRecords.push({lod:source.lod,sourceSHA256:source.sha256,
  nodes,joints:skin.joints,inverseBinds:inverse.map(m=>m.toArray()),
  frames,clips:rigClips,localSamples:await write('.localtrs',local)});
 console.log('V15_WALKER_LOCAL_RIG',JSON.stringify({lod:source.lod,nodes:nodes.length,
   joints:skin.joints.length,frames,localBytes:local.length,clips:rigClips.map(c=>({name:c.name,channels:c.channels.length}))}));
 console.log('V15_WALKER_RIG',JSON.stringify({lod:source.lod,jointCount,frames,triangles:ids.length/3,clips,low,high,normal:!!normalTexture,surface:!!surfaceTexture,floorRange:[Math.min(...floorSamples),Math.max(...floorSamples)]}));
}
await writeFile(path.join(out,'RIG.json'),JSON.stringify({schema:1,records:rigRecords},null,2));
await writeFile(path.join(out,'WALKER.json'),JSON.stringify({schema:1,records},null,2));
await writeFile(path.join(out,'CONVERSION_MANIFEST.json'),JSON.stringify({textures:[...textures.values()]},null,2));
console.log('V15_WALKER_SOURCE PASS',records.length);
