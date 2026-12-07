import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {bakeSteamCloud,validateSteamParticles} from './steam-source.mjs';
import {buildCanyonShafts} from './source-light-effects.mjs';
import {fromOldFrame} from '../../Engine/Scene/js/city-config.js';
import {buildFurniture} from './furniture-pack.mjs';
import {buildSurfaceFixtures} from './surface-fixtures.mjs';
import {buildStaticPack} from './static-chunks.mjs';
const input=resolve('Build/V8Capture'),out=resolve('Build/NativeWorld');
const read=async n=>JSON.parse(await readFile(resolve(input,n),'utf8'));
const capture=await read('street.json');
const {binary,index}=buildStaticPack(capture,await read('street-provenance.json'),64,2_000_000,true);
const actors=JSON.parse(await readFile(resolve(out,'actors.index.json'),'utf8'));
const fixtures=await buildSurfaceFixtures(out,actors.lanes);
for(const t of fixtures.templates){
 capture.templates.push(t);
 const count=t.placements.length/20;
 capture.stats.furnitureMeshes++;capture.stats.furnitureInstances+=count;
 capture.stats.furnitureTriangles+=count*t.vertices.length/12;
}
const furniture=buildFurniture(capture.templates);
index.surfaceFixtures=fixtures.counts;
console.log('V14_SURFACE_FIXTURES '+JSON.stringify(fixtures.counts));
const signalTemplates=capture.templates.filter(t=>['V14-Avenue-Signal-Lens','V14-Street-Signal-Lens'].includes(t.name));
if(signalTemplates.length!==2)throw Error('missing unified yellow signal heads');
const junctions=new Set(),zones=new Set();
for(const t of signalTemplates)for(let i=0;i<t.placements.length;i+=20){
 const p=t.placements.slice(i,i+20),x=p[18],z=p[19];
 if(![x,z].every(Number.isFinite)||Math.hypot(p[12]-x,p[14]-z)>40)throw Error('invalid signal junction binding');
 junctions.add(x+','+z);zones.add(Math.floor(x/256)+','+Math.floor(z/256));
}
if(junctions.size<=63||zones.size<12)throw Error('street signal distribution did not expand');
index.signalCoverage={junctions:junctions.size,zones:zones.size,heads:signalTemplates.reduce((n,t)=>n+t.placements.length/20,0),authority:'native-lane-snapshot',admission:'linked-dual-axis-v1'};
console.log('V14_SIGNAL_COVERAGE '+JSON.stringify(index.signalCoverage));
if(furniture.index.instanceCount+capture.stats.nonInstancedMeshes!==capture.stats.furnitureInstances||furniture.index.expandedTriangles+capture.stats.nonInstancedTriangles!==capture.stats.furnitureTriangles||capture.triangles.length/11!==capture.stats.nonInstancedTriangles+capture.stats.paintStrips*2)throw Error('street geometry conservation failed');
const sites=Buffer.from(JSON.stringify(capture.treeSites)+'\n');
for(const t of capture.treeSites){
 if(![t.x,t.z,t.scale,t.y??0,t.species??0].every(Number.isFinite)||t.scale<=0||Math.abs(t.x)>1e6||Math.abs(t.z)>1e6)throw Error('invalid original tree site');
}
index.treeSites=capture.treeSites.length;
index.treeSitesSHA256=createHash('sha256').update(sites).digest('hex');
const lamps=[
 ...capture.lamps.cobra.map(s=>({x:s.x,y:s.y,z:s.z,tx:s.tx,tz:s.tz,color:0xffe8c2,intensity:88,range:25,spot:true})),
 ...capture.lamps.point.map(s=>({x:s.x,y:s.y,z:s.z,tx:s.x,tz:s.z,color:s.color,intensity:s.intensity,range:s.dist,spot:false})),
 ...capture.lamps.stores
];
if(capture.lamps.stores.length!==capture.stats.buildingDetails.awnings||capture.lamps.stores.some(s=>s.store!==true||s.spot!==true||s.range!==12))throw Error('source store lamp coverage');
if(lamps.length<100||lamps.length>100000)throw Error('invalid original lamp count');
for(const l of lamps){
 if(![l.x,l.y,l.z,l.tx,l.tz,l.color,l.intensity,l.range].every(Number.isFinite)||Math.max(Math.abs(l.x),Math.abs(l.z),Math.abs(l.tx),Math.abs(l.tz))>1e6||l.y<=0||l.y>100||l.range<=0||l.range>50||l.intensity<=0||l.intensity>1000||!Number.isInteger(l.color)||l.color<0||l.color>0xffffff)throw Error('invalid original lamp site');
}
const lampBytes=Buffer.from(JSON.stringify(lamps)+'\n');
index.lampSites=lamps.length;
index.lampSitesSHA256=createHash('sha256').update(lampBytes).digest('hex');
index.captureStats=capture.stats;
index.furnitureInstances=furniture.index.instanceCount;
index.furnitureTriangles=furniture.index.expandedTriangles;
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'world-street.bin'),binary);
await writeFile(resolve(out,'furniture-mesh.bin'),furniture.mesh);
await writeFile(resolve(out,'furniture-poses.bin'),furniture.poses);
await writeFile(resolve(out,'furniture.index.json'),JSON.stringify(furniture.index)+'\n');
console.log('Original instanced furniture '+JSON.stringify({templates:furniture.index.types.length,instances:furniture.index.instanceCount,expandedTriangles:furniture.index.expandedTriangles,meshBytes:furniture.mesh.length,poseBytes:furniture.poses.length}));
await writeFile(resolve(out,'world-street.index.json'),JSON.stringify(index)+'\n');
await writeFile(resolve(out,'world-tree-sites.json'),sites);
await writeFile(resolve(out,'world-lamps.json'),lampBytes);
const steamSource=await readFile('Engine/Scene/js/tsl-materials.js');
const steam=validateSteamParticles(capture.steam);
const shaftSource=await readFile('Engine/Scene/js/street-details.js');
const shafts=buildCanyonShafts(shaftSource.toString('utf8'),fromOldFrame);
const texture=Buffer.concat(bakeSteamCloud(steamSource.toString('utf8')).map(l=>Buffer.from(l)));
const digest=b=>createHash('sha256').update(b).digest('hex');
const particles=Buffer.alloc(steam.length*48);
steam.flat().forEach((v,i)=>particles.writeFloatLE(v,i*4));
await writeFile(resolve(out,'steam.rgba'),texture);
await writeFile(resolve(out,'steam-particles.bin'),particles);
await writeFile(resolve(out,'steam.index.json'),JSON.stringify({schema:'nyc-source-steam.v1',width:256,height:256,mips:9,particles:steam.length,textureBytes:texture.length,particleBytes:particles.length,textureSHA256:digest(texture),particleSHA256:digest(particles),sourceSHA256:digest(steamSource),shaftSourceSHA256:digest(shaftSource),shafts})+'\n');
console.log('Original street pack '+JSON.stringify({counts:index.counts,stats:index.captureStats,chunks:index.chunks.length,bytes:index.bytes,treeSites:index.treeSites,lampSites:index.lampSites}));
