import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
import {buildActorPack} from './actor-pack.mjs';
import {validatePedestrianRoutes} from './pedestrian-routes-pack.mjs';
import {buildTransitLines,validateTransitLines} from './transit-lines.mjs';
const input=resolve('Build/V8Capture'),out=resolve('Build/NativeWorld');
const read=async name=>JSON.parse(await readFile(resolve(input,name),'utf8'));
const capture=await read('actors.json'),provenance=await read('actors-provenance.json');
const {binary,index}=buildActorPack(capture,provenance);
const taxi=buildActorPack({...capture,mesh:capture.taxi},provenance);
if(!capture.taxi.some((v,i)=>i%9===8&&v===6))throw Error('original taxi roof sign absent');
index.taxi={vertices:taxi.index.vertices,bytes:taxi.index.bytes,sha256:taxi.index.sha256};
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'sedan.bin'),binary);
await writeFile(resolve(out,'taxi.bin'),taxi.binary);
for(const name of ['suv','bus']){
 const pack=buildActorPack({...capture,mesh:capture[name]},provenance);
 index[name]={vertices:pack.index.vertices,bytes:pack.index.bytes,sha256:pack.index.sha256};
 await writeFile(resolve(out,name+'.bin'),pack.binary);
}
if(!capture.bus.some((v,i)=>i%9===2&&Math.abs(v)>5.5)||!capture.bus.some((v,i)=>i%9===8&&v===6))throw Error('original bus body/sign missing');
if(!Number.isInteger(capture.busInteriorVertices)||capture.busInteriorVertices<360||capture.busInteriorVertices>=index.bus.vertices||capture.busInteriorVertices%3)throw Error('bus interior vertex span');
index.busInteriorVertices=capture.busInteriorVertices;
if(capture.busDetailVertices!==1512||capture.busDetailVertices>=capture.busInteriorVertices)throw Error('V13 bus detail suffix missing');
index.busDetailVertices=capture.busDetailVertices;
const sign=capture.busSign;
if(!Array.isArray(sign)||sign.length!==256*64*4||!sign.every(v=>Number.isInteger(v)&&v>=0&&v<=255))throw Error('invalid original bus sign RGBA');
const signBytes=Buffer.from(sign);
if(!sign.some((v,i)=>i%4===0&&v>240))throw Error('empty original bus sign');
index.busSign={width:256,height:64,bytes:signBytes.length,sha256:createHash('sha256').update(signBytes).digest('hex')};
await writeFile(resolve(out,'bus-sign.rgba'),signBytes);
const stops=capture.transitStops;
if(!Array.isArray(stops)||!stops.length||stops.length>index.lanes.length)throw Error('transit stop count');
let previous=-1;
for(const stop of stops){
 if(!Number.isInteger(stop.lane)||stop.lane<=previous||stop.lane>=index.lanes.length||!Number.isFinite(stop.s)||stop.s<12||stop.s>index.lanes[stop.lane].length-12)throw Error('invalid transit stop');
 previous=stop.lane;
}
index.transitStops=stops;
index.transitLines=buildTransitLines(index.lanes,stops);
validateTransitLines(index.lanes,stops,index.transitLines);
console.log('Synthetic reciprocal transit lines: '+index.transitLines.length/2);
console.log('Curb-matched synthetic transit stops: '+stops.length);
const person=capture.person;
function binaryFloats(values){
 if(!Array.isArray(values)||!values.length||!values.every(Number.isFinite))throw Error('invalid pedestrian floats');
 const b=Buffer.alloc(values.length*4);values.forEach((x,i)=>b.writeFloatLE(x,i*4));return b;
}
if(person.mesh.length%36||person.mesh.length>12*200000||person.idle.length!==120||person.walk.frames.length%120||person.run.frames.length%120)throw Error('person layout');
for(let i=0;i<person.mesh.length;i+=12){
 const v=person.mesh.slice(i,i+12);
 if(v.slice(0,3).some(x=>Math.abs(x)>3)||!Number.isInteger(v[3])||v[3]<0||v[3]>7||![v[8],v[9]].every(x=>Number.isInteger(x)&&x>=0&&x<15)||v[10]<0||v[10]>1||![v[7],v[11]].every(x=>Number.isInteger(x)&&x>=0&&x<=0xffffff))throw Error('person skin/morph');
}
const pm=binaryFloats(person.mesh),poses=binaryFloats([...person.idle,...person.walk.frames,...person.run.frames]);
const sha=b=>createHash('sha256').update(b).digest('hex');
if(!person.mesh.some((v,i)=>i%12===7&&v!==0)||!person.mesh.some((v,i)=>i%12===11&&v!==0))throw Error('V13 source morph data missing');
index.person={morphEncoding:'hair-s8x3-6mm/girth-s12x2-4096',vertices:person.mesh.length/12,meshBytes:pm.length,meshSHA256:sha(pm),poseBytes:poses.length,poseSHA256:sha(poses),walkFrames:person.walk.frames.length/120,runFrames:person.run.frames.length/120};
await writeFile(resolve(out,'person-mesh.bin'),pm);await writeFile(resolve(out,'person-poses.bin'),poses);
const ride=capture.ride;
if(ride.bikePose.length!==48*120||ride.motorPose.length!==120)throw Error('ride pose count');
index.ride={};
for(const [name,mesh] of [['bike',ride.bikeMesh],['motorcycle',ride.motorMesh]]){
 if(!mesh.length||mesh.length%36||mesh.length>12*200000)throw Error('ride mesh layout');
 for(let i=0;i<mesh.length;i+=12){
  if(mesh.slice(i,i+3).some(x=>Math.abs(x)>4)||!Number.isInteger(mesh[i+3])||mesh[i+3]<0||mesh[i+3]>0xffffff||![0,1,2,3].includes(mesh[i+7]))throw Error('ride mesh values');
 }
 const b=binaryFloats(mesh);await writeFile(resolve(out,name+'.bin'),b);
 index.ride[name]={vertices:mesh.length/12,bytes:b.length,sha256:sha(b)};
}
if(!Number.isInteger(ride.motorBaseVertices)||ride.motorBaseVertices<=0||ride.motorBaseVertices%3||ride.motorDetailVertices!==936||ride.motorBaseVertices+ride.motorDetailVertices!==index.ride.motorcycle.vertices)throw Error('V13 motorcycle detail accounting');
index.ride.motorcycle.baseVertices=ride.motorBaseVertices;
index.ride.motorcycle.detailVertices=ride.motorDetailVertices;
if(!Number.isInteger(ride.bikeBaseVertices)||ride.bikeBaseVertices<=0||ride.bikeBaseVertices%3||!Number.isInteger(ride.bikeDetailVertices)||ride.bikeDetailVertices<=0||ride.bikeDetailVertices%3||ride.bikeBaseVertices+ride.bikeDetailVertices!==index.ride.bike.vertices)throw Error('V13 bicycle detail accounting');
index.ride.bike.baseVertices=ride.bikeBaseVertices;index.ride.bike.detailVertices=ride.bikeDetailVertices;
const rider=binaryFloats([...ride.bikePose,...ride.motorPose]);
await writeFile(resolve(out,'rider-poses.bin'),rider);
index.ride.poses={bytes:rider.length,sha256:sha(rider),frames:49};
const hm=capture.heli;
if(!hm.length||hm.length%36||hm.length>12*200000)throw Error('helicopter mesh layout');
for(let i=0;i<hm.length;i+=12)if(hm.slice(i,i+3).some(x=>Math.abs(x)>12)||![0,1,2,3,4,5].includes(hm[i+3])||![0,1,2].includes(hm[i+7]))throw Error('helicopter parts');
const heli=binaryFloats(hm);index.helicopter={vertices:hm.length/12,bytes:heli.length,sha256:sha(heli)};
if(!Number.isInteger(capture.heliBaseVertices)||capture.heliBaseVertices<=0||capture.heliBaseVertices%3||capture.heliDetailVertices!==1008||capture.heliBaseVertices+capture.heliDetailVertices!==index.helicopter.vertices)throw Error('V13 helicopter detail accounting');
index.helicopter.baseVertices=capture.heliBaseVertices;index.helicopter.detailVertices=capture.heliDetailVertices;
await writeFile(resolve(out,'helicopter.bin'),heli);
const routes=validatePedestrianRoutes(capture.pedestrianRoutes);
const routesData=Buffer.from(JSON.stringify(routes));
if(routesData.length>64*1024*1024)throw Error('pedestrian route bytes');
index.pedestrians={schema:'nyc-native-pedestrians.v2',count:routes.length,bytes:routesData.length,sha256:sha(routesData)};
await writeFile(resolve(out,'pedestrian-routes.json'),routesData);
await writeFile(resolve(out,'actors.index.json'),JSON.stringify(index)+'\n');
console.log('Original helicopter '+JSON.stringify(index.helicopter));
console.log('Two-wheel assets '+JSON.stringify(index.ride));
console.log('Original pedestrian '+JSON.stringify(index.person));
console.log(JSON.stringify({vertices:index.vertices,lanes:index.lanes.length,links:index.lanes.reduce((a,l)=>a+l.links.length,0),bytes:index.bytes,sha256:index.sha256}));
