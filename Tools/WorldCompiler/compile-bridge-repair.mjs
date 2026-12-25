// Compile the isolated repair bundle, verify actual source-to-visual parity
// using R94's independent verifier, then export exact visual cell-local
// contact records for the C++ harness (not a shipping world package).
import {readFile,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import {buildStaticPack,sourceTriangleLimit,splitTriangle} from './static-chunks.mjs';
import {evidenceFromCapture,verifyBridgeContactEvidence} from './bridge-contact-evidence.mjs';
import {planAllRepairs,sampleProfile,repairIDs} from './bridge-approach-repair.mjs';
const root=resolve('Build/V15BridgeRepairCapture'),baselineDir=resolve('Build/V8Capture');
const read=async(dir,name)=>JSON.parse(await readFile(resolve(dir,name),'utf8'));
const digest=b=>createHash('sha256').update(b).digest('hex');
const baselineBytes=await readFile(resolve(baselineDir,'bridge-contact-evidence.json'));
const baseline=JSON.parse(baselineBytes);
const baselineReceipt=await read(baselineDir,'bridge-contact-receipt.json');
const plan=await read(root,'bridge-repair-plan.json');
const provenance=await read(root,'scenery-provenance.json');
if(baseline.schema!=='nyc-bridge-contact-evidence.v1'||baseline.visualParity!=='exact-fragment-records'||
   baselineReceipt.sha256!==digest(baselineBytes)||baselineReceipt.bytes!==baselineBytes.length||
   baselineReceipt.visualSHA256!==baseline.visualSHA256||
   plan.captureSHA256!==digest(await readFile(resolve('Tools/WorldCompiler/capture-scenery.mjs')))||
   plan.patchSHA256!==digest(await readFile(resolve('Tools/WorldCompiler/bridge-approach-repair.mjs')))||
   JSON.stringify(baseline.provenance)!==JSON.stringify(provenance)||
   JSON.stringify(plan.originalProvenance)!==JSON.stringify(provenance)||
   plan.admission!=='held-not-shipping')throw Error('bridge repair baseline provenance');
await import(pathToFileURL(resolve(root,'scenery.js')).href);
const capture=globalThis.nycCaptureScenery();
const pack=buildStaticPack(capture,provenance,64,sourceTriangleLimit('scenery'),false,2);
const evidence=evidenceFromCapture(capture,provenance,pack);
pack.index.bridgeContactEvidence=evidence.receipt;
verifyBridgeContactEvidence(evidence.bytes,pack);
const geometry=b=>JSON.stringify(b.parts.map(p=>p.triangles.map(({tri,rgb})=>({tri,rgb}))));
const reports=[],cells=new Map(),routes=[];
let contactCount=0,degenerate=0,unstable=0;
function localTriangle(part){
  return part.tri.map(p=>[Math.fround(Math.max(0,Math.min(64,p[0]-part.x*64))),Math.fround(p[1]),
    Math.fround(Math.max(0,Math.min(64,p[2]-part.z*64)))]);
}
function classify(t){
  const [a,b,c]=t,u=b.map((n,i)=>n-a[i]),v=c.map((n,i)=>n-a[i]);
  const nx=u[1]*v[2]-u[2]*v[1],ny=u[2]*v[0]-u[0]*v[2],nz=u[0]*v[1]-u[1]*v[0];
  if(ny<=1e-7)return 'degenerate';
  if(Math.hypot(nx,nz)>ny*.25+1e-10)return 'unstable';
  return 'valid';
}
const plans=planAllRepairs();
for(const bridge of evidence.data.bridges){
  const old=baseline.bridges.find(b=>b.id===bridge.id);
  if(!old)throw Error('bridge repair missing baseline identity');
  if(!repairIDs.includes(bridge.id)){
    if(geometry(old)!==geometry(bridge))throw Error('bridge repair unrelated deck changed '+bridge.id);
    continue;
  }
  if(bridge.maxGrade>.200001||bridge.seamMax.spatial>.002||bridge.steepSegments!==0||
     bridge.width!==old.width||bridge.segments<old.segments)
    throw Error('bridge repair grade/seam/width/count contract '+bridge.id);
  const id=bridge.id==='brooklyn'?1:2,p=plans.find(p=>p.id===bridge.id);
  const sampled=sampleProfile(p);
  routes.push({id,points:sampled.points.map(v=>[v.x,v.y,v.z])});
  let valid=0,invalid=0;
  for(const part of bridge.parts)for(const {tri} of part.triangles)for(const clip of splitTriangle(tri,64)){
    const local=localTriangle(clip),kind=classify(local);
    // Reject unsupported float32 fragments from the contact fixture and
    // account for them; they remain present in the actual visual pack.
    // A fixture with any nonzero unstable slope is not traversal-ready.
    if(kind!=='valid'){if(kind==='degenerate')degenerate++;else unstable++;invalid++;continue;}
    const key=clip.x+','+clip.z,cell=cells.get(key)??{x:clip.x,z:clip.z,rows:[]};
    cell.rows.push([id,part.segment,...local.flat()]);
    if(cell.rows.length>2048||++contactCount>60000)throw Error('bridge repair native contact budget');
    cells.set(key,cell);valid++;
  }
  reports.push({id:bridge.id,before:{grade:old.maxGrade,seam:old.seamMax.spatial,segments:old.segments},
    after:{grade:bridge.maxGrade,seam:bridge.seamMax.spatial,segments:bridge.segments},valid,invalid,
    extensionStart:p.extensionStart,extensionEnd:p.extensionEnd});
}
if(reports.length!==2||!contactCount||degenerate||unstable)throw Error('bridge repair missing target or unqualified visual contact fragment');
const ordered=[...cells.values()].sort((a,b)=>a.x-b.x||a.z-b.z);
const lines=['NYC_BRIDGE_FIXTURE_V1',String(ordered.length)];
for(const c of ordered){
  lines.push([c.x,c.z,c.rows.length].join(' '));
  for(const row of c.rows)lines.push(row.join(' '));
}
lines.push(String(routes.length));
for(const route of routes){
  lines.push([route.id,route.points.length].join(' '));
  for(const point of route.points)lines.push(point.join(' '));
}
const fixture=Buffer.from(lines.join('\n')+'\n');
const receipt={schema:'nyc-bridge-repair-receipt.v1',admission:'held-not-shipping',
  originalSourceSHA256:baseline.visualSHA256,candidateSourceSHA256:pack.index.binarySHA256,
  sourceTriangles:pack.index.sourceCount,visualFragments:pack.index.fragments,
  evidenceSHA256:evidence.receipt.sha256,materialSHA256:digest(pack.materialBinary),
  attributeSHA256:digest(pack.attributeBinary),fixtureSHA256:digest(fixture),
  exactUnchangedDecks:4,contactCount,cells:cells.size,degenerate,unstable,reports,
  blockers:plan.blockers};
await writeFile(resolve(root,'bridge-contact-evidence.json'),evidence.bytes);
await writeFile(resolve(root,'bridge-repair-contact-fixture.txt'),fixture);
await writeFile(resolve(root,'bridge-repair-receipt.json'),JSON.stringify(receipt)+'\n');
console.log('BRIDGE_REPAIR_VISUAL_PARITY '+JSON.stringify(receipt));
