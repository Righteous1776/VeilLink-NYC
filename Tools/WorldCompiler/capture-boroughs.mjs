import {build} from 'esbuild';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash} from 'node:crypto';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture'),original=resolve(root,'boroughs.js');
await mkdir(out,{recursive:true});
const anchor='  const buildingMat = createBoroughBuildingMaterial();';
let patched=0;
await build({stdin:{resolveDir:root,sourcefile:'native-boroughs-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {buildBoroughs} from './boroughs.js';
globalThis.nycCaptureBoroughs=()=>buildBoroughs(new THREE.Scene()).nativeBuildings;
`},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(out,'boroughs.js'),
plugins:[{name:'original-borough-list',setup(b){b.onLoad({filter:/boroughs\.js$/},async args=>{
 if(resolve(args.path)!==original)return;
 const source=await readFile(args.path,'utf8');
 if(source.split(anchor).length!==2)throw Error('borough capture anchor changed');
 patched++;
 return {contents:source.replace(anchor,'  return {nativeBuildings:{list,stats}};\n'+anchor),loader:'js',resolveDir:dirname(args.path)};
});}}]});
if(patched!==1)throw Error('borough hook count');
const provenance={};
for(const name of ['boroughs.js','city-config.js','nyc-geodata.js','tsl-materials.js'])provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
await writeFile(resolve(out,'boroughs-provenance.json'),JSON.stringify(provenance));
