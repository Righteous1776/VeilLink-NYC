import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {buildStaticPack} from './static-chunks.mjs';
import {attachLandmarkAudit} from './landmark-audit.mjs';
const input=resolve('Build/V8Capture'),out=resolve('Build/NativeWorld');
const read=async n=>JSON.parse(await readFile(resolve(input,n),'utf8'));
const capture=await read('terrain.json');
const {binary,index,materialBinary,attributeBinary}=buildStaticPack(capture,await read('terrain-provenance.json'),256);
index.landmarkSwatches=capture.stats.landmarkSwatches;
for(const rgb of [0x6b9e8c,0x9e9482]){
  let found=false;
  for(let offset=12;offset<binary.length;offset+=16){if(binary.readFloatLE(offset)===rgb){found=true;break;}}
  if(!found)throw Error('original landmark swatch missing from binary '+rgb.toString(16));
}
attachLandmarkAudit(index,capture,'terrain');
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'world-terrain.bin'),binary);
if(!materialBinary)throw Error('material protocol required');
await writeFile(resolve(out,'world-terrain.materials.bin'),materialBinary);
if(!attributeBinary)throw Error('vertex attribute protocol required');
await writeFile(resolve(out,'world-terrain.attributes.bin'),attributeBinary);
await writeFile(resolve(out,'world-terrain.index.json'),JSON.stringify(index)+'\n');
console.log(JSON.stringify({counts:index.counts,chunks:index.chunks.length,fragments:index.fragments,bytes:index.bytes,sha256:index.binarySHA256}));
