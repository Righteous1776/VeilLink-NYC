import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {buildStaticPack} from './static-chunks.mjs';
const input=resolve('Build/V8Capture'),out=resolve('Build/NativeWorld');
const read=async n=>JSON.parse(await readFile(resolve(input,n),'utf8'));
const capture=await read('street.json');
const {binary,index}=buildStaticPack(capture,await read('street-provenance.json'),64,2_000_000);
const sites=Buffer.from(JSON.stringify(capture.treeSites)+'\n');
for(const t of capture.treeSites){
 if(![t.x,t.z,t.scale,t.y??0,t.species??0].every(Number.isFinite)||t.scale<=0||Math.abs(t.x)>1e6||Math.abs(t.z)>1e6)throw Error('invalid original tree site');
}
index.treeSites=capture.treeSites.length;
index.treeSitesSHA256=createHash('sha256').update(sites).digest('hex');
index.captureStats=capture.stats;
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'world-street.bin'),binary);
await writeFile(resolve(out,'world-street.index.json'),JSON.stringify(index)+'\n');
await writeFile(resolve(out,'world-tree-sites.json'),sites);
console.log('Original street pack '+JSON.stringify({counts:index.counts,stats:index.captureStats,chunks:index.chunks.length,bytes:index.bytes,treeSites:index.treeSites}));
