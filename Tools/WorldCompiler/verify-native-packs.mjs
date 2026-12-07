import {validatePedestrianRoutes} from './pedestrian-routes-pack.mjs';
import {sourceTriangleLimit} from './static-chunks.mjs';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {verifyLandmarkAudit} from './landmark-audit.mjs';
import {verifyLandmarkCollision} from './landmark-collision.mjs';
import {buildSignalAdmission,signalSiteKey} from './signal-admission.mjs';
import {verifyMaterialPack} from './material-protocol.mjs';
import {verifyAttributePack} from './geometry-attributes.mjs';
import {verifyLandmarkCoverage} from './landmark-restoration.mjs';
import {verifyLandUse} from './urban-environment.mjs';
import {verifyLibertyEnhancement} from './liberty-hd.mjs';
import {bakeSteamCloud,validateSteamParticles} from './steam-source.mjs';
import {buildCanyonShafts} from './source-light-effects.mjs';
import {verifyWaterWaveMips} from './water-wave.mjs';
import {buildWaterReflection} from './water-reflection.mjs';
import * as waveGeo from '../../Engine/Scene/js/city-config.js';
const dir=resolve(process.argv[2]||'Build/NativeWorld');
for(const [name,scope] of [['static','manhattan'],['terrain','outer']]){
 const index=JSON.parse(await readFile(resolve(dir,'world-'+name+'.index.json'),'utf8'));
 const data=await readFile(resolve(dir,'landmark-collision-'+scope+'.json'));
 console.log('V14_LANDMARK_COLLISION '+JSON.stringify(verifyLandmarkCollision(data,index.landmarkCollision,scope)));
}
const streetIndex=JSON.parse(await readFile(resolve(dir,'world-street.index.json'),'utf8'));
if(streetIndex.signalCoverage?.authority!=='native-lane-snapshot'||streetIndex.signalCoverage?.admission!=='linked-dual-axis-v1'||streetIndex.signalCoverage.junctions<=63||streetIndex.signalCoverage.zones<12)throw Error('street signal coverage regression');
const artwork=JSON.parse(await readFile(resolve(dir,'source-artwork.index.json'),'utf8'));
if(artwork.schema!=='nyc-source-artwork.v1'||Object.keys(artwork.entries??{}).sort().join(',')!=='billboards,plates,stores'||Object.keys(artwork.sources??{}).sort().join(',')!=='actor-models.js,buildings.js,tsl-materials.js')throw Error('source artwork index');
for(const [name,hash] of Object.entries(artwork.sources)){
 const bytes=await readFile(resolve('Engine/Scene/js',name));
 if(createHash('sha256').update(bytes).digest('hex')!==hash)throw Error('source artwork provenance '+name);
}
for(const [name,w,h,slices,mips] of [['billboards',512,256,6,10],['plates',128,64,4,8],['stores',512,96,5,10]]){
 const e=artwork.entries[name],data=await readFile(resolve(dir,name+'.rgba'));
 const size=Array.from({length:mips},(_,l)=>Math.max(1,w>>l)*Math.max(1,h>>l)*4).reduce((a,b)=>a+b,0);
 if(e.file!==name+'.rgba'||e.width!==w||e.height!==h||e.slices!==slices||e.mips!==mips||e.bytes!==slices*size||data.length!==e.bytes||createHash('sha256').update(data).digest('hex')!==e.sha256)throw Error('source artwork pack '+name);
 const distinct=new Set();
 for(let slice=0;slice<slices;slice++){
  const start=slice*size,base=data.subarray(start,start+w*h*4);
  const red=new Set();for(let i=0;i<base.length;i+=4){red.add(base[i]);if(base[i+3]!==255)throw Error('source artwork alpha');}
  if(red.size<=8)throw Error('blank artwork '+name);
  distinct.add(createHash('sha256').update(base).digest('hex'));
 }
 if(distinct.size!==slices)throw Error('duplicate artwork '+name);
}

const wave=JSON.parse(await readFile(resolve(dir,'water-wave.index.json'),'utf8'));
const waveBytes=await readFile(resolve(dir,'water-wave.rgba16f'));
const waveSource=await readFile(resolve('Engine/Scene/js','tsl-materials.js'));
const digest=b=>createHash('sha256').update(b).digest('hex');
if(wave.schema!=='nyc-source-water-wave.v1'||wave.format!=='rgba16float-le'||wave.width!==256||wave.height!==256||wave.mips!==9||wave.bytes!==699048||waveBytes.length!==wave.bytes||digest(waveBytes)!==wave.sha256||digest(waveSource)!==wave.sourceSHA256)throw Error('original FFT wave asset integrity');
if(wave.geographySHA256!==digest(await readFile('Engine/Scene/js/city-config.js'))||wave.geodataSHA256!==digest(await readFile('Engine/Scene/js/nyc-geodata.js'))||JSON.stringify(wave.reflection)!==JSON.stringify(buildWaterReflection(waveSource.toString('utf8'),waveGeo)))throw Error('source water reflection geography');
let waveOffset=0;
const waveLevels=Array.from({length:9},(_,level)=>{
 const width=256>>level,data=new Uint16Array(width*width*4);
 for(let i=0;i<data.length;i++){data[i]=waveBytes.readUInt16LE(waveOffset);waveOffset+=2;}
 return {width,height:width,data};
});
const waveStats=verifyWaterWaveMips(waveLevels);
if(waveOffset!==waveBytes.length||JSON.stringify(wave.statistics)!==JSON.stringify(waveStats))throw Error('original FFT wave statistics');
console.log('Original FFT wave moments verified: '+JSON.stringify(waveStats));

const steam=JSON.parse(await readFile(resolve(dir,'steam.index.json'),'utf8'));
const steamTexture=await readFile(resolve(dir,'steam.rgba')),steamParticles=await readFile(resolve(dir,'steam-particles.bin'));
if(steam.schema!=='nyc-source-steam.v1'||steam.width!==256||steam.height!==256||steam.mips!==9||steam.particles!==504||steam.textureBytes!==349524||steam.particleBytes!==504*48||steamTexture.length!==steam.textureBytes||steamParticles.length!==steam.particleBytes||digest(steamTexture)!==steam.textureSHA256||digest(steamParticles)!==steam.particleSHA256||digest(waveSource)!==steam.sourceSHA256)throw Error('source steam asset integrity');
const shaftSource=await readFile('Engine/Scene/js/street-details.js');
if(steam.shaftSourceSHA256!==digest(shaftSource)||JSON.stringify(steam.shafts)!==JSON.stringify(buildCanyonShafts(shaftSource.toString('utf8'),waveGeo.fromOldFrame)))throw Error('source canyon shafts');
validateSteamParticles(Array.from({length:504},(_,i)=>Array.from({length:12},(_,j)=>steamParticles.readFloatLE(i*48+j*4))));
if(!steamTexture.equals(Buffer.concat(bakeSteamCloud(waveSource.toString('utf8')).map(l=>Buffer.from(l)))))throw Error('source steam texture bytes');
const packs=[['lines','nyc-native-lines.v1',64,48],['massing','nyc-native-massing.v2',64,48],['skyline','nyc-native-massing.v2',256,48],['static','nyc-native-static.v1',64,48],['scenery','nyc-native-static.v1',64,48],['street','nyc-native-static.v1',64,48],['boroughs','nyc-native-boroughs.v1',256,64],['terrain','nyc-native-static.v1',256,48]];
for(const [name,schema,cell,record] of packs){
 const stem='world-'+name;
 const index=JSON.parse(await readFile(resolve(dir,stem+'.index.json'),'utf8'));
 const data=await readFile(resolve(dir,stem+'.bin'));
 if(!Number.isSafeInteger(index.sourceCount)||index.sourceCount<=0||index.sourceCount>sourceTriangleLimit(name))throw Error(stem+' source count exceeds pack budget');
 if(index.schema!==schema||index.cellMeters!==cell||index.recordBytes!==record||index.bytes!==data.length||
    index.fragments*record!==data.length||createHash('sha256').update(data).digest('hex')!==index.binarySHA256)throw Error(stem+' index/binary mismatch');
 if(['static','terrain','scenery'].includes(name)){
  const audit=verifyLandmarkAudit(index,name);
  const materialData=await readFile(resolve(dir,stem+'.materials.bin')),attributeData=await readFile(resolve(dir,stem+'.attributes.bin'));
  const p=verifyMaterialPack(index,data,materialData);
  const attributes=verifyAttributePack(index,attributeData);
  if(name==='static'||name==='terrain'){
    const coverage=verifyLandmarkCoverage(index,data,materialData,attributeData,name);
    if(name==='static'){
      const signs=coverage['times-square-broadway'];
      if(!signs||signs.fragments<=0||signs.families.billboard!==signs.fragments||signs.uvVertices!==signs.fragments*3)throw Error('original Broadway billboard geometry/material coverage');
      const themes=new Set(p.materials.filter(m=>m.family==='billboard').map(m=>m.parameters.themeIndex));
      if(themes.size!==6||![0,1,2,3,4,5].every(i=>themes.has(i)))throw Error('original billboard theme coverage');
      console.log('Broadway source billboard fragments: '+signs.fragments);
    }
    if(name==='terrain')console.log('Liberty HD geometry verified: '+JSON.stringify(verifyLibertyEnhancement(index.libertyEnhancement,index,coverage)));
    for(const key of ['empire-state','chrysler','statue-of-liberty'])if(coverage[key])console.log('Landmark restoration '+key+': '+JSON.stringify(coverage[key]));
  }
  console.log('Geometry attributes '+name+': '+JSON.stringify(attributes));
  console.log('Material protocol '+name+': '+p.materials.length+' descriptors, '+p.bytes+' bytes, '+index.fragments+' bound triangles');
  console.log('Landmark audit '+name+': '+Object.keys(audit.sourceScopes).length+' named source scopes, '+audit.emittedScopes.landmark.triangles+' emitted landmark triangles; '+audit.emittedScopes.landmark.unresolvedNodeColorTriangles+' unresolved node-color triangles');
 }
 if(name==='street'){
  const sites=await readFile(resolve(dir,'world-tree-sites.json'));
  if(createHash('sha256').update(sites).digest('hex')!==index.treeSitesSHA256||JSON.parse(sites).length!==index.treeSites)throw Error('tree sites mismatch');
  const lamps=await readFile(resolve(dir,'world-lamps.json'));
  if(createHash('sha256').update(lamps).digest('hex')!==index.lampSitesSHA256||JSON.parse(lamps).length!==index.lampSites||index.lampSites<100)throw Error('lamp sites mismatch');
 }
 let cursor=0;
 const seenCells=new Map();
 for(const c of index.chunks){
  const key=c.x+','+c.z,prior=seenCells.get(key);
  if(c.page===undefined){
    if(prior)throw Error(stem+' duplicate cell');
  }else{
    if(name!=='scenery'||!Number.isInteger(c.page)||c.page<0||c.page>1||
      (prior ? c.page!==1||prior.page!==0||prior.count!==Math.floor(1048576/record)||prior.offset+prior.bytes!==c.offset : c.page!==0))
      throw Error(stem+' invalid page sequence');
  }
  seenCells.set(key,c);
  if(c.offset!==cursor||c.bytes!==c.count*record||c.bytes<=0||c.bytes>1048576||c.offset+c.bytes>data.length||
    createHash('sha256').update(data.subarray(c.offset,c.offset+c.bytes)).digest('hex')!==c.sha256)throw Error(stem+' cell mismatch');
  cursor+=c.bytes;
 }
 if(cursor!==data.length)throw Error(stem+' incomplete coverage');
 console.log(stem+' verified: '+data.length+' bytes; '+index.chunks.length+' cells');
}
const landUse=JSON.parse(await readFile(resolve(dir,'world-land-use.index.json'),'utf8'));
verifyLandUse(landUse,await readFile(resolve(dir,'world-land-use.rgba')));
console.log('Original land use verified: '+JSON.stringify(landUse.coverage));
const furniture=JSON.parse(await readFile(resolve(dir,'furniture.index.json'),'utf8'));
const fm=await readFile(resolve(dir,'furniture-mesh.bin')),fp=await readFile(resolve(dir,'furniture-poses.bin'));
if(furniture.schema!=='nyc-native-furniture.v1'||fm.length!==furniture.meshBytes||fp.length!==furniture.poseBytes||fp.length!==furniture.instanceCount*80||createHash('sha256').update(fm).digest('hex')!==furniture.meshSHA256||createHash('sha256').update(fp).digest('hex')!==furniture.poseSHA256)throw Error('furniture digest');
let mc=0,pc=0,expanded=0;
for(const t of furniture.types){
 if(t.offset!==mc||!Number.isSafeInteger(t.vertices)||t.vertices<=0||t.vertices%3||mc+t.vertices*16>fm.length)throw Error('furniture mesh span');
 const architecture=t.name.startsWith('Architecture-');
 for(let j=mc;j<mc+t.vertices*16;j+=16){
  for(let k=0;k<3;k++){const x=fm.readFloatLE(j+k*4);if(!Number.isFinite(x)||Math.abs(x)>1e6)throw Error('furniture spatial coordinate');}
  const w=fm.readFloatLE(j+12);
  if(architecture?(!Number.isInteger(w)||w<0||w>0xffffff):(!Number.isFinite(w)||Math.abs(w)>1e6))throw Error('furniture packed vertex lane');
 }
 mc+=t.vertices*16;
}
for(const g of furniture.groups){if(g.offset!==pc||g.count<=0||!furniture.types[g.type])throw Error('furniture instance span');pc+=g.count*80;expanded+=g.count*furniture.types[g.type].vertices/3;}
if(mc!==fm.length||pc!==fp.length||expanded!==furniture.expandedTriangles)throw Error('furniture incomplete');
if(!streetIndex.surfaceFixtures||streetIndex.surfaceFixtures.manholes<=0||streetIndex.surfaceFixtures.drains<=0||!streetIndex.streetFixtureCollision)throw Error('missing V14 surface or standing fixture inventory');
const surfaceCounts={'V14-Road-Manhole':0,'V14-Road-Drain':0};
for(const g of furniture.groups){const name=furniture.types[g.type].name;if(Object.hasOwn(surfaceCounts,name))surfaceCounts[name]+=g.count;}
if(surfaceCounts['V14-Road-Manhole']!==streetIndex.surfaceFixtures.manholes||surfaceCounts['V14-Road-Drain']!==streetIndex.surfaceFixtures.drains)throw Error('surface fixture count mismatch');
// Independently verify persisted transforms and exact ground collision rows.
execFileSync(process.execPath,[fileURLToPath(new URL('./standing-fixtures.mjs',import.meta.url)),dir,'--verify'],{stdio:'inherit'});
execFileSync(process.execPath,[fileURLToPath(new URL('./wall-fixtures.mjs',import.meta.url)),dir,'--verify'],{stdio:'inherit'});
const signalActors=JSON.parse(await readFile(resolve(dir,'actors.index.json'),'utf8'));
const allowsSignal=buildSignalAdmission(signalActors.lanes,signalActors.curves);
const admittedSignals=new Set();let admittedHeads=0;
for(const g of furniture.groups){
 const n=furniture.types[g.type].name;
 if(n!=='V14-Avenue-Signal-Lens'&&n!=='V14-Street-Signal-Lens')continue;
 for(let j=g.offset;j<g.offset+g.count*80;j+=80){
  const x=fp.readFloatLE(j+72),z=fp.readFloatLE(j+76);
  if(!allowsSignal(x,z))throw Error('uncontrolled fixture '+x+','+z);
  admittedSignals.add(signalSiteKey(x,z));admittedHeads++;
 }
}
if(admittedSignals.size!==streetIndex.signalCoverage.junctions||admittedHeads!==streetIndex.signalCoverage.heads)throw Error('signal count mismatch');
console.log('V14_SIGNAL_ADMISSION PASS '+admittedSignals.size+' sites '+admittedHeads+' heads');
const architectureCounts=JSON.parse(await readFile(resolve(dir,'world-street.index.json'),'utf8')).captureStats.buildingDetails;
const expectedArchitecture={
 'Architecture-Cornice':[architectureCounts?.cornices,24],
 'Architecture-WaterTowerTrestle':[architectureCounts?.waterTowers,26],
 'Architecture-WaterTowerBarrel':[architectureCounts?.waterTowers,21],
 'Architecture-WaterTowerRoof':[architectureCounts?.waterTowers,25],
 'Architecture-HVAC':[architectureCounts?.hvacUnits,22],
 'Architecture-Awning':[architectureCounts?.awnings,23],
 'Architecture-StoreFascia':[architectureCounts?.awnings,null],
 'Architecture-ScaffoldShed':[architectureCounts?.scaffoldSheds,27],
 'Architecture-Yard':[architectureCounts?.yards,33]
};
for(const [name,[expected,family]] of Object.entries(expectedArchitecture)){
 if(!Number.isSafeInteger(expected)||expected<=0)throw Error('missing source architecture '+name);
 const matches=furniture.types.map((t,i)=>({t,i})).filter(v=>v.t.name===name);
 if(matches.length!==1)throw Error('architecture shared template '+name);
 const {t,i}=matches[0];let count=0;
 for(let j=t.offset+12;j<t.offset+t.vertices*16;j+=16){
  const uv=fm.readFloatLE(j);
  if(!Number.isInteger(uv)||uv<0||uv>0xffffff)throw Error('architecture UV lane '+name);
 }
 const themes=new Set();
 for(const g of furniture.groups.filter(g=>g.type===i)){
  count+=g.count;
  for(let j=g.offset;j<g.offset+g.count*80;j+=80){
   const id=fp.readFloatLE(j+68);
   if(family===null?(!Number.isInteger(id)||id<28||id>32):id!==family)throw Error('architecture material lane '+name);
   if(fp.readFloatLE(j+72)!==0||fp.readFloatLE(j+76)!==0)throw Error('architecture reserved lane '+name);
   themes.add(id);
  }
 }
 if(count!==expected||family===null&&themes.size!==5)throw Error('architecture instance conservation '+name);
}
let escapeFloors=0,escapeProxies=0;
const nearBySite=new Map(),farBySite=new Map();
const siteKey=j=>[0,2,8,10,12,14].map(i=>fp.readFloatLE(j+i*4)).join(',');
const proxyTypes=furniture.types.map((t,i)=>({t,i})).filter(x=>x.t.name==='Architecture-EscapeProxy');
if(proxyTypes.length!==1||proxyTypes[0].t.vertices!==36)throw Error('source escape proxy template');
const proxy=proxyTypes[0],proxyParts=new Map();
for(let j=proxy.t.offset+12;j<proxy.t.offset+proxy.t.vertices*16;j+=16){
 const uv=fm.readFloatLE(j),part=Math.floor(uv/2097152);
 if(!Number.isInteger(uv)||uv<0||![1,3,4].includes(part))throw Error('source escape proxy part');
 proxyParts.set(part,(proxyParts.get(part)||0)+1);
}
if(proxyParts.get(1)!==18||proxyParts.get(3)!==12||proxyParts.get(4)!==6)throw Error('source escape proxy planes');
for(const g of furniture.groups.filter(g=>g.type===proxy.i)){
 escapeProxies+=g.count;
 for(let j=g.offset;j<g.offset+g.count*80;j+=80){
  const storey=fp.readFloatLE(j+72),nominal=fp.readFloatLE(j+76),floors=(nominal-1)/storey+1;
  if(fp.readFloatLE(j+68)!==35||!Number.isFinite(floors)||storey<=0||storey>10||Math.abs(floors-Math.round(floors))>1e-5||Math.round(floors)<2||Math.round(floors)>7||Math.abs(fp.readFloatLE(j+20)-(nominal-1+storey/3.5*3.2))>1e-4)throw Error('source escape proxy placement');
  const key=siteKey(j);farBySite.set(key,(farBySite.get(key)||0)+Math.round(floors));
 }
}
for(const [i,t] of furniture.types.entries()){
 if(!t.name.startsWith('Architecture-Escape-'))continue;
 if(!/^Architecture-Escape-[01]-[01]-[01]$/.test(t.name))throw Error('escape variant name');
 const [parity,flight,ladder]=t.name.split('-').slice(2).map(Number);
 const parts=new Set();
 for(let j=t.offset+12;j<t.offset+t.vertices*16;j+=16){
  const uv=fm.readFloatLE(j),part=Math.floor(uv/2097152);
  if(!Number.isInteger(uv)||uv<0||part>4||(!flight&&(part===2||part===3))||(!ladder&&part===4))throw Error('escape geometry flags');
  parts.add(part);
 }
 if(!parts.has(0)||!parts.has(1)||Boolean(flight)!==parts.has(2)||Boolean(flight)!==parts.has(3)||Boolean(ladder)!==parts.has(4))throw Error('escape source part coverage');
 for(const g of furniture.groups.filter(g=>g.type===i)){
  escapeFloors+=g.count;
  for(let j=g.offset;j<g.offset+g.count*80;j+=80){
   if(fp.readFloatLE(j+68)!==34||fp.readFloatLE(j+72)!==0||fp.readFloatLE(j+76)!==0)throw Error('escape material lane');
   const key=siteKey(j);nearBySite.set(key,(nearBySite.get(key)||0)+1);
  }
 }
}
if(!Number.isSafeInteger(architectureCounts.fireEscapes)||architectureCounts.fireEscapes<=0||escapeFloors!==architectureCounts.escapeFloors||escapeFloors<architectureCounts.fireEscapes*2||escapeFloors>architectureCounts.fireEscapes*7)throw Error('source escape floor conservation');
if(escapeProxies!==architectureCounts.fireEscapes||nearBySite.size!==farBySite.size||[...nearBySite].some(([key,n])=>farBySite.get(key)!==n))throw Error('near/far escape site conservation');
const storeLamps=JSON.parse(await readFile(resolve(dir,'world-lamps.json'),'utf8')).filter(l=>l.store===true);
if(storeLamps.length!==architectureCounts.awnings||storeLamps.some(l=>l.spot!==true||l.range!==12||l.y!==4.35||Math.abs(Math.hypot(l.tx-l.x,l.tz-l.z)-1.4)>1e-6))throw Error('source storefront light coverage');
console.log('Original architecture restored: '+JSON.stringify(architectureCounts));
console.log('Furniture verified: '+furniture.instanceCount+' instances, '+expanded+' equivalent triangles');
const index=JSON.parse(await readFile(resolve(dir,'actors.index.json'),'utf8'));
const data=await readFile(resolve(dir,'sedan.bin'));
if(index.schema!=='nyc-native-actors.v2'||index.bytes!==data.length||index.vertices*48!==data.length||
 createHash('sha256').update(data).digest('hex')!==index.sha256)throw Error('actor pack mismatch');
const pr=index.pedestrians,prData=await readFile(resolve(dir,'pedestrian-routes.json'));
if(pr?.schema!=='nyc-native-pedestrians.v2'||pr.bytes!==prData.length||pr.bytes>64*1024*1024||createHash('sha256').update(prData).digest('hex')!==pr.sha256||validatePedestrianRoutes(JSON.parse(prData)).length!==pr.count)throw Error('pedestrian route pack mismatch');
const taxi=await readFile(resolve(dir,'taxi.bin'));
if(index.taxi?.bytes!==taxi.length||index.taxi?.vertices*48!==taxi.length||createHash('sha256').update(taxi).digest('hex')!==index.taxi.sha256)throw Error('taxi pack mismatch');
let hasSign=false;for(let i=12;i<taxi.length;i+=48)if(taxi.readFloatLE(i)===6)hasSign=true;
if(!hasSign)throw Error('taxi sign absent');
 const {validateTransitLines}=await import('./transit-lines.mjs');
 validateTransitLines(index.lanes,index.transitStops,index.transitLines);
if(!Array.isArray(index.transitStops)||!index.transitStops.length||index.transitStops.length>index.lanes.length)throw Error('transit stop count');
let previousStop=-1;
for(const s of index.transitStops){
 if(!Number.isInteger(s.lane)||s.lane<=previousStop||s.lane>=index.lanes.length||!Number.isFinite(s.s)||s.s<12||s.s>index.lanes[s.lane].length-12)throw Error('transit stop invalid');
 previousStop=s.lane;
}
if(!Number.isInteger(index.busInteriorVertices)||index.busInteriorVertices<360||index.busInteriorVertices>=index.bus.vertices||index.busInteriorVertices%3)throw Error('bus interior span');
if(index.busDetailVertices!==1512||index.busDetailVertices>=index.busInteriorVertices)throw Error('V13 bus detail suffix missing');
 const busSign=await readFile(resolve(dir,'bus-sign.rgba')),bs=index.busSign;
if(bs?.width!==256||bs?.height!==64||bs.bytes!==65536||busSign.length!==bs.bytes||createHash('sha256').update(busSign).digest('hex')!==bs.sha256)throw Error('bus sign pack mismatch');
for(const name of ['suv','bus']){
 const mesh=await readFile(resolve(dir,name+'.bin')),meta=index[name];
 if(!meta||meta.bytes!==mesh.length||meta.vertices*48!==mesh.length||createHash('sha256').update(mesh).digest('hex')!==meta.sha256)throw Error(name+' pack mismatch');
}
const person=index.person,personMesh=await readFile(resolve(dir,'person-mesh.bin')),personPoses=await readFile(resolve(dir,'person-poses.bin'));
if(!person||person.vertices<=0||person.vertices%3||person.meshBytes!==person.vertices*48||personMesh.length!==person.meshBytes||personPoses.length!==person.poseBytes||person.poseBytes!==(1+person.walkFrames+person.runFrames)*480||createHash('sha256').update(personMesh).digest('hex')!==person.meshSHA256||createHash('sha256').update(personPoses).digest('hex')!==person.poseSHA256)throw Error('person pack mismatch');
if(person.morphEncoding!=='hair-s8x3-6mm/girth-s12x2-4096')throw Error('V13 person morph encoding');
let hairMorph=0,girthMorph=0;
for(let i=0;i<personMesh.length;i+=48){
 const h=personMesh.readFloatLE(i+28),g=personMesh.readFloatLE(i+44);
 if(![h,g].every(x=>Number.isInteger(x)&&x>=0&&x<=0xffffff))throw Error('V13 person morph lane');
 if(h)hairMorph++;if(g)girthMorph++;
}
if(!hairMorph||!girthMorph)throw Error('V13 person morph coverage');
for(const name of ['bike','motorcycle']){
 const b=await readFile(resolve(dir,name+'.bin')),m=index.ride?.[name];
 if(!m||m.vertices<=0||m.vertices%3||m.bytes!==m.vertices*48||b.length!==m.bytes||createHash('sha256').update(b).digest('hex')!==m.sha256)throw Error('ride mesh mismatch '+name);
}
const bike=index.ride.bike;
if(!Number.isInteger(bike.baseVertices)||bike.baseVertices<=0||bike.baseVertices%3||!Number.isInteger(bike.detailVertices)||bike.detailVertices<=0||bike.detailVertices%3||bike.baseVertices+bike.detailVertices!==bike.vertices)throw Error('V13 bicycle detail accounting');
const bikeBytes=await readFile(resolve(dir,'bike.bin'));
const bikeGroups=new Set();for(let i=0;i<bikeBytes.length;i+=48)bikeGroups.add(bikeBytes.readFloatLE(i+28));
if(![0,1,2,3].every(g=>bikeGroups.has(g)))throw Error('V13 bicycle animation group coverage');
const motor=index.ride.motorcycle;
if(!Number.isInteger(motor.baseVertices)||motor.baseVertices<=0||motor.baseVertices%3||motor.detailVertices!==936||motor.baseVertices+motor.detailVertices!==motor.vertices)throw Error('V13 motorcycle detail suffix missing');
const motorBytes=await readFile(resolve(dir,'motorcycle.bin'));
for(let i=motor.baseVertices*48;i<motorBytes.length;i+=48){
 if(motorBytes.readFloatLE(i+28)!==0)throw Error('V13 motorcycle body fitting assigned to moving wheel group');
}
const rider=await readFile(resolve(dir,'rider-poses.bin')),rp=index.ride.poses;
if(rp.frames!==49||rider.length!==49*480||rider.length!==rp.bytes||createHash('sha256').update(rider).digest('hex')!==rp.sha256)throw Error('rider poses mismatch');
const heli=await readFile(resolve(dir,'helicopter.bin')),hi=index.helicopter;
if(!hi||hi.vertices<=0||hi.vertices%3||hi.bytes!==hi.vertices*48||heli.length!==hi.bytes||createHash('sha256').update(heli).digest('hex')!==hi.sha256)throw Error('helicopter pack mismatch');
if(!Number.isInteger(hi.baseVertices)||hi.baseVertices<=0||hi.baseVertices%3||hi.detailVertices!==1008||hi.baseVertices+hi.detailVertices!==hi.vertices)throw Error('V13 helicopter detail accounting');
for(let i=hi.baseVertices*48;i<heli.length;i+=48)if(heli.readFloatLE(i+28)!==0)throw Error('V13 helicopter exterior detail assigned to rotor');
const trees=JSON.parse(await readFile(resolve(dir,'trees.index.json'),'utf8'));
if(trees.schema!=='nyc-native-trees.v1'||trees.types.length!==15||trees.mips.length!==11||trees.count<=100)throw Error('tree schema');
for(const name of ['trees-mesh.bin','trees-atlas.bin','trees-placements.json']){
 const b=await readFile(resolve(dir,name)),f=trees.files[name];
 if(b.length!==f.bytes||createHash('sha256').update(b).digest('hex')!==f.sha256)throw Error('tree file mismatch '+name);
}
const sites=await readFile(resolve(dir,'world-tree-sites.json'));
if(createHash('sha256').update(sites).digest('hex')!==trees.sourceSitesSHA256)throw Error('tree source mismatch');
let offset=0;
for(const t of trees.types){if(t.offset!==offset||t.vertices<=0||t.vertices%3)throw Error('tree mesh span');offset+=t.vertices*48;}
if(offset!==trees.files['trees-mesh.bin'].bytes)throw Error('tree mesh coverage');
offset=0;
for(let i=0;i<trees.mips.length;i++){const m=trees.mips[i],w=1024>>i;if(m.width!==w||m.offset!==offset||m.bytes!==w*w*4)throw Error('tree mip span');offset+=m.bytes;}
if(offset!==trees.files['trees-atlas.bin'].bytes)throw Error('tree mip coverage');
if(JSON.parse(await readFile(resolve(dir,'trees-placements.json'),'utf8')).length!==trees.count)throw Error('tree placement count');
console.log('All native world packages verified');
