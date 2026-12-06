import {readFile,writeFile,mkdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {DataUtils} from 'three';
import * as geo from '../../Engine/Scene/js/city-config.js';
import {buildWaterReflection} from './water-reflection.mjs';
import {buildWaterWaveMips,verifyWaterWaveMips} from './water-wave.mjs';
const source=await readFile('Engine/Scene/js/tsl-materials.js');
const levels=buildWaterWaveMips(source.toString('utf8'),DataUtils.toHalfFloat);
const statistics=verifyWaterWaveMips(levels);
const reflection=buildWaterReflection(source.toString('utf8'),geo);
const data=Buffer.alloc(levels.reduce((n,l)=>n+l.data.length*2,0));
let offset=0;
for(const l of levels)for(const bits of l.data){data.writeUInt16LE(bits,offset);offset+=2;}
const sha256=b=>createHash('sha256').update(b).digest('hex');
const out=resolve('Build/NativeWorld');
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'water-wave.rgba16f'),data);
await writeFile(resolve(out,'water-wave.index.json'),JSON.stringify({
 schema:'nyc-source-water-wave.v1',width:256,height:256,mips:9,format:'rgba16float-le',
 bytes:data.length,sha256:sha256(data),sourceSHA256:sha256(source),statistics,reflection,geographySHA256:sha256(await readFile('Engine/Scene/js/city-config.js')),geodataSHA256:sha256(await readFile('Engine/Scene/js/nyc-geodata.js'))
})+'\n');
console.log('Source FFT wave:',data.length,'bytes',JSON.stringify(statistics));
