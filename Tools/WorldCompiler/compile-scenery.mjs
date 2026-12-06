import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {buildStaticPack,sourceTriangleLimit,auditStaticCellDensity} from './static-chunks.mjs';
import {attachLandmarkAudit} from './landmark-audit.mjs';
const input=resolve('Build/V8Capture'),output=resolve(process.argv[2]||'Build/NativeWorld');
const read=async name=>JSON.parse(await readFile(resolve(input,name),'utf8'));
const capture=await read('scenery.json');
let pack;
try{
  pack=buildStaticPack(capture,await read('scenery-provenance.json'),64,sourceTriangleLimit('scenery'),false,2);
}catch(error){
  // On overflow, report complete density evidence, never waive the cap.
  if(error instanceof Error && error.message.startsWith('static cell too large ')){
    console.error('SCENERY_CELL_DENSITY '+JSON.stringify(auditStaticCellDensity(capture,64,sourceTriangleLimit('scenery'))));
  }
  throw error;
}
const {binary,index,materialBinary,attributeBinary}=pack;
attachLandmarkAudit(index,capture,'scenery');
await mkdir(output,{recursive:true});
await writeFile(resolve(output,'world-scenery.bin'),binary);
if(!materialBinary)throw Error('material protocol required');
await writeFile(resolve(output,'world-scenery.materials.bin'),materialBinary);
if(!attributeBinary)throw Error('vertex attribute protocol required');
await writeFile(resolve(output,'world-scenery.attributes.bin'),attributeBinary);
await writeFile(resolve(output,'world-scenery.index.json'),JSON.stringify(index)+'\n');
console.log(JSON.stringify({counts:index.counts,degenerate:index.degenerate,chunks:index.chunks.length,fragments:index.fragments,bytes:index.bytes,sha256:index.binarySHA256}));
