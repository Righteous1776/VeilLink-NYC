import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {buildStaticPack} from './static-chunks.mjs';
import {attachLandmarkAudit} from './landmark-audit.mjs';
import {buildLandmarkCollision} from './landmark-collision.mjs';
import {compactSidecarDigests} from './sidecar-digests.mjs';
import {buildLandUse} from './urban-environment.mjs';
const input=resolve('Build/V8Capture'),out=resolve('Build/NativeWorld');
const read=async n=>JSON.parse(await readFile(resolve(input,n),'utf8'));
const capture=await read('terrain.json');
const {binary,index,materialBinary,attributeBinary}=buildStaticPack(capture,await read('terrain-provenance.json'),256);
index.landmarkSwatches=capture.stats.landmarkSwatches;
index.libertyEnhancement=capture.libertyEnhancement;
for(const rgb of [0x6b9e8c,0x9e9482]){
  let found=false;
  for(let offset=12;offset<binary.length;offset+=16){if(binary.readFloatLE(offset)===rgb){found=true;break;}}
  if(!found)throw Error('original landmark swatch missing from binary '+rgb.toString(16));
}
attachLandmarkAudit(index,capture,'terrain');
await mkdir(out,{recursive:true});
const collision=buildLandmarkCollision(capture.landmarkCollision,'outer');
index.landmarkCollision=collision.index;
await writeFile(resolve(out,'landmark-collision-outer.json'),collision.binary);
const landUse=buildLandUse(await read('land-use.json'));
await writeFile(resolve(out,'world-land-use.rgba'),landUse.binary);
await writeFile(resolve(out,'world-land-use.index.json'),JSON.stringify(landUse.index)+'\n');
await writeFile(resolve(out,'world-terrain.bin'),binary);
if(!materialBinary)throw Error('material protocol required');
await writeFile(resolve(out,'world-terrain.materials.bin'),materialBinary);
if(!attributeBinary)throw Error('vertex attribute protocol required');
await writeFile(resolve(out,'world-terrain.attributes.bin'),attributeBinary);
// The 131k-cell terrain index exceeded the original 32 MiB bound with
// repeated inline material/attribute digests. Intern them without weakening
// cell authentication. Omit only the implicit all-ground ownership runs.
compactSidecarDigests(index);
index.landmarkCoverage.defaultScope='ground';
for(const c of index.chunks)if(c.scopeRuns.length===1&&c.scopeRuns[0][0]==='ground'&&c.scopeRuns[0][1]===c.count)delete c.scopeRuns;
const indexText=JSON.stringify(index)+'\n',indexBytes=Buffer.byteLength(indexText);
if(indexBytes>32*1024*1024)throw Error('compact terrain index exceeds runtime budget: '+indexBytes);
await writeFile(resolve(out,'world-terrain.index.json'),indexText);
console.log('Compact terrain index '+indexBytes+' bytes; '+index.sidecarDigests.length+' distinct sidecar digests');
console.log(JSON.stringify({counts:index.counts,chunks:index.chunks.length,fragments:index.fragments,bytes:index.bytes,sha256:index.binarySHA256}));
