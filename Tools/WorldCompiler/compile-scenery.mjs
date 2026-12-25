import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {buildStaticPack,sourceTriangleLimit,auditStaticCellDensity} from './static-chunks.mjs';
import {attachLandmarkAudit} from './landmark-audit.mjs';
import {evidenceFromCapture,verifyBridgeContactEvidence} from './bridge-contact-evidence.mjs';
const input=resolve('Build/V8Capture'),output=resolve(process.argv[2]||'Build/NativeWorld');
const read=async name=>JSON.parse(await readFile(resolve(input,name),'utf8'));
const capture=await read('scenery.json');
const provenance=await read('scenery-provenance.json');
let pack;
try{
  pack=buildStaticPack(capture,provenance,64,sourceTriangleLimit('scenery'),false,2);
}catch(error){
  // On overflow, report complete density evidence, never waive the cap.
  if(error instanceof Error && error.message.startsWith('static cell too large ')){
    console.error('SCENERY_CELL_DENSITY '+JSON.stringify(auditStaticCellDensity(capture,64,sourceTriangleLimit('scenery'))));
  }
  throw error;
}
const {binary,index,materialBinary,attributeBinary}=pack;
attachLandmarkAudit(index,capture,'scenery');
// Keep bridge evidence out of NativeWorld runtime resources; only the compact
// receipt is bound to the exact scenery index. Fail before publishing a pack
// if any authored upper-deck triangle cannot be matched to visible fragments.
const contact=evidenceFromCapture(capture,provenance,pack);
index.bridgeContactEvidence=contact.receipt;
verifyBridgeContactEvidence(contact.bytes,pack);
await writeFile(resolve(input,'bridge-contact-evidence.json'),contact.bytes);
console.log('BRIDGE_CONTACT_EVIDENCE '+JSON.stringify(contact.receipt));
await mkdir(output,{recursive:true});
await writeFile(resolve(output,'world-scenery.bin'),binary);
if(!materialBinary)throw Error('material protocol required');
await writeFile(resolve(output,'world-scenery.materials.bin'),materialBinary);
if(!attributeBinary)throw Error('vertex attribute protocol required');
await writeFile(resolve(output,'world-scenery.attributes.bin'),attributeBinary);
await writeFile(resolve(output,'world-scenery.index.json'),JSON.stringify(index)+'\n');
console.log(JSON.stringify({counts:index.counts,degenerate:index.degenerate,chunks:index.chunks.length,fragments:index.fragments,bytes:index.bytes,sha256:index.binarySHA256}));
