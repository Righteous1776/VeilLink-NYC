// Use the same authoring blocks as buildings.js, not the island-wide asphalt
// material. These are GAME lot domains; they are not surveyed cadastral parcels.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {BLOCKS} from '../../Engine/Scene/js/city-config.js';
const sha=b=>createHash('sha256').update(b).digest('hex');
const [world,out,extent]=process.argv.slice(2);
if(extent!==undefined&&extent!=='regional')throw Error('domain extent');
const radius=extent==='regional'?1536:512;
if(!world||!out)throw Error('world and output required');
const index=JSON.parse(await readFile(resolve(world,'world-static.index.json')));
const provenance={};
for(const name of ['city-config.js','city-grid.js','nyc-geodata.js','buildings.js']){
    const digest=sha(await readFile(resolve('Engine/Scene/js',name)));
    if(index.sourceProvenance[name]!==digest)throw Error('source version mismatch '+name);
    provenance[name]=digest;
}
function rectangle(rect,angle,px,pz){
    if(rect.length!==4||!rect.every(Number.isFinite))throw Error('invalid lot rectangle');
    const [x0,x1,z0,z1]=rect;
    if(!(x0<x1&&z0<z1))throw Error('invalid lot extent');
    const c=Math.cos(angle),s=Math.sin(angle);
    return [[x0,z0],[x1,z0],[x1,z1],[x0,z1]].map(([x,z])=>
        [px+(x-px)*c+(z-pz)*s,pz-(x-px)*s+(z-pz)*c]);
}
const blocks=[];
for(const b of BLOCKS){
    if(b.maxX< -radius||b.minX>radius||b.maxZ< -radius||b.minZ>radius)continue;
    if(!Number.isInteger(b.id)||!Number.isFinite(b.park)||!b.poly.every(p=>Number.isFinite(p.x)&&Number.isFinite(p.z)))throw Error('invalid block');
    const lots=[];
    if(!(b.park>.6||b.median)){
        for(const [angle,px,pz,rects] of b.frames||[[0,0,0,b.rects]]){
            if(![angle,px,pz].every(Number.isFinite)||!Array.isArray(rects))throw Error('invalid lot frame');
            for(const rect of rects)lots.push(rectangle(rect,angle,px,pz));
        }
    }
    blocks.push({id:b.id,park:b.park,median:b.median,curb:b.poly.map(p=>[p.x,p.z]),lots});
}
if(!blocks.length||!blocks.some(b=>b.lots.length))throw Error('empty domains');
await writeFile(out,JSON.stringify({schema:'nyc-v15-buildable-domains.v1',status:'game-authoring-domains',sourceProvenance:provenance,blocks}));
console.log(JSON.stringify({blocks:blocks.length,lots:blocks.reduce((n,b)=>n+b.lots.length,0),sourceProvenance:provenance}));
