import { readFile,mkdir,writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { GEO } from '../../Engine/Scene/js/nyc-geodata.js';
import { buildMassingPack } from './massing-chunks.mjs';
const capture=resolve('Build/V8Capture');
const buckets=JSON.parse(await readFile(resolve(capture,'massing.json'),'utf8'));
const provenance=JSON.parse(await readFile(resolve(capture,'provenance.json'),'utf8'));
const {binary,index}=buildMassingPack(buckets,GEO,provenance);
const out=resolve(process.argv[2]||'Build/NativeWorld');
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'world-massing.bin'),binary);
await writeFile(resolve(out,'world-massing.index.json'),JSON.stringify(index)+'\n');
console.log(JSON.stringify({counts:index.counts,chunks:index.chunks.length,unique:index.sourceCount,fragments:index.fragments,bytes:index.bytes,sha256:index.binarySHA256}));

const skyline=buildMassingPack(buckets,GEO,provenance,{cell:256,buildingsOnly:true});
if(skyline.index.sourceCount!==index.counts.building)throw Error('skyline source count changed');
await writeFile(resolve(out,'world-skyline.bin'),skyline.binary);
await writeFile(resolve(out,'world-skyline.index.json'),JSON.stringify(skyline.index)+'\n');
console.log('Original skyline '+JSON.stringify({unique:skyline.index.sourceCount,chunks:skyline.index.chunks.length,bytes:skyline.index.bytes,sha256:skyline.index.binarySHA256}));
