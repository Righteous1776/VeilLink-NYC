import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {buildStaticPack} from './static-chunks.mjs';
const input=resolve('Build/V8Capture'),out=resolve('Build/NativeWorld');
const read=async n=>JSON.parse(await readFile(resolve(input,n),'utf8'));
const {binary,index}=buildStaticPack(await read('terrain.json'),await read('terrain-provenance.json'),256);
const capture=await read('terrain.json');
index.landmarkSwatches=capture.stats.landmarkSwatches;
for(const rgb of [0x6b9e8c,0x9e9482]){
  let found=false;
  for(let offset=12;offset<binary.length;offset+=16){if(binary.readFloatLE(offset)===rgb){found=true;break;}}
  if(!found)throw Error('original landmark swatch missing from binary '+rgb.toString(16));
}
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'world-terrain.bin'),binary);
await writeFile(resolve(out,'world-terrain.index.json'),JSON.stringify(index)+'\n');
console.log(JSON.stringify({counts:index.counts,chunks:index.chunks.length,fragments:index.fragments,bytes:index.bytes,sha256:index.binarySHA256}));
