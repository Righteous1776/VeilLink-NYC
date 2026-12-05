import {build} from 'esbuild';
import {mkdir,readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve,dirname} from 'node:path';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture'),source=resolve(root,'trees.js');
await mkdir(out,{recursive:true});
let patched=0;
await build({stdin:{resolveDir:root,sourcefile:'native-trees-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {createTreeField} from './trees.js';
globalThis.nycCaptureTrees=(sites)=>{
 const f=createTreeField(new THREE.Scene(),sites).native;
 if(!f)throw Error('original tree hook missing');
 const types=f.types.map(t=>{
   const g=t.geo,p=g.attributes.position,n=g.attributes.normal,uv=g.attributes.uv,a=g.attributes.aTree;
   const vertices=[];
   for(let j=0;j<g.index.count;j++){
     const i=g.index.getX(j);
     vertices.push(p.getX(i),p.getY(i),p.getZ(i),a.getX(i),n.getX(i),n.getY(i),n.getZ(i),a.getY(i),uv.getX(i),uv.getY(i),a.getZ(i),a.getW(i));
   }
   return {name:t.name,vertices};
 });
 const placements=sites.map((_,i)=>({
   matrix:Array.from(f.mats.subarray(i*16,i*16+16)),tint:Array.from(f.data.subarray(i*4,i*4+4)),
   tier:f.tier[i],center:[f.px[i],f.py[i],f.pz[i]],
   types:[0,1,2].map(l=>f.types.indexOf(f.meshes[f.meshOf[i*3+l]].type))
 }));
 function b64(bytes){let s='';for(let i=0;i<bytes.length;i+=32768)s+=String.fromCharCode(...bytes.subarray(i,i+32768));return btoa(s);}
 return {types,placements,mips:f.atlas.texture.mipmaps.map(m=>({width:m.width,height:m.height,data:b64(m.data)}))};
};
`},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(out,'trees.js'),
plugins:[{name:'native-original-tree-geometry',setup(b){
 b.onLoad({filter:/trees\.js$/},async args=>{
  if(resolve(args.path)!==source)return;
  let s=await readFile(args.path,'utf8');
  const anchor='  const instanced = meshes.map((m) => {';
  if(s.split(anchor).length!==2)throw Error('tree capture anchor changed');
  patched++;
  s=s.replace(anchor,'  return {native:{atlas,types,mats,data,tier,px,py,pz,meshOf,meshes}};\n'+anchor);
  return {contents:s,loader:'js',resolveDir:dirname(args.path)};
 });
}}]});
if(patched!==1)throw Error('tree hook count');
const provenance={};
for(const name of ['trees.js','tsl-materials.js','street-details.js','city-grid.js'])provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
await writeFile(resolve(out,'trees-provenance.json'),JSON.stringify(provenance));
