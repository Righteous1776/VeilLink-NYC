// Build-only capture of original Manhattan procedural massing. The original
// checked-in sources are untouched; no browser code is required at game runtime.
import { build } from 'esbuild';
import { readFile, mkdir, writeFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { resolve, dirname } from 'node:path';
const root=resolve('Engine/Scene/js');
const original=resolve(root,'buildings.js');
const anchor='  const unitBox = new THREE.BoxGeometry(1, 1, 1);';
const output=resolve('Build/V8Capture');
await mkdir(output,{recursive:true});
const provenance={};
for(const name of ['buildings.js','city-grid.js','city-config.js','nyc-geodata.js','tsl-materials.js','fire-escapes.js']){
  provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
}
let instrumented=0;
await build({
  stdin:{contents:`
    import * as THREE from 'three/webgpu';
    import { buildCityGrid } from './city-grid.js';
    import { buildCityBlocks } from './buildings.js';
    globalThis.nycCaptureMassing = () => {
      const scene = new THREE.Scene();
      buildCityGrid(scene);
      const result = buildCityBlocks(scene);
      if (!Array.isArray(result.nativeMassing)) throw Error('original capture hook missing');
      if(!Array.isArray(result.nativeBroadway)||!result.nativeBroadway.length)throw Error('original Broadway signs missing');
      if(!Array.isArray(result.nativeDetails)||!result.nativeDetails.length)throw Error('original building details missing');
      return {details:result.nativeDetails,billboards:result.nativeBroadway,buckets:result.nativeMassing.map((items,mat)=>items.map((b,i)=>({
        x:b.x,y:b.y,z:b.z,w:b.w,h:b.h,d:b.d,ry:b.ry||0,tone:b.tone??0.5,mat,
        faces:b.faces??[0,0,0,0], seed:((i*29)%1000)+0.1+0.8*(b.tone??0.5)
      })))};
    };
  `,resolveDir:root,sourcefile:'native-massing-entry.js'},
  bundle:true,format:'iife',platform:'browser',target:'es2022',
  outfile:resolve(output,'capture.js'),
  plugins:[{name:'original-massing-capture',setup(b){
    b.onLoad({filter:/buildings\.js$/},async args=>{
      if(resolve(args.path)!==original)return;
      const source=await readFile(args.path,'utf8');
      if(source.split(anchor).length!==2)throw Error('original massing anchor changed; audit required');
      instrumented++;
      // Buckets have already been populated and rotated into world space here.
      // Do not run the subsequent GPU/texture/detail pool creation.
      return {contents:source.replace(anchor,'  return { nativeMassing: buckets, nativeBroadway: broadwayBillboards, nativeDetails: allBlocks.map(b=>({cornices:b.cornices,waterTowers:b.waterTowers,hvacUnits:b.hvacUnits,fireEscapes:b.fireEscapes,awnings:b.awnings,scaffoldSheds:b.scaffoldSheds,yards:b.yards,ry:b.ry||0})) };\n'+anchor),loader:'js',resolveDir:dirname(args.path)};
    });
  }}]
});
if(instrumented!==1)throw Error('capture must instrument precisely one original module');
await writeFile(resolve(output,'provenance.json'),JSON.stringify(provenance)+'\n');
