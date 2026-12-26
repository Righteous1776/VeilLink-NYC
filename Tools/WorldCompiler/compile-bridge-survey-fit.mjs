// Keep exact source renderer and native contact parity. This builds an
// isolated visual candidate, not a shipping world. No invisible seam filler.
import {readFile,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import {buildStaticPack,sourceTriangleLimit,splitTriangle} from './static-chunks.mjs';
import {evidenceFromCapture,verifyBridgeContactEvidence} from './bridge-contact-evidence.mjs';
import {verifyFitPlan,fitStationTables,profileCorrection} from './bridge-survey-fit.mjs';
const root=resolve('Build/R97Fit'),oldRoot=resolve(process.argv[2]||'Build/R96BridgeHost/V15BridgeRepairCapture');
const read=async(dir,name)=>JSON.parse(await readFile(resolve(dir,name),'utf8'));
const digest=b=>createHash('sha256').update(b).digest('hex');
const need=(v,label)=>{if(!v)throw Error('survey fit compile '+label)};
const fitBytes=await readFile(resolve(root,'fit-plan.json')),fit=JSON.parse(fitBytes),compact=verifyFitPlan(fit);
const tables=fitStationTables(fit);
const baselineBytes=await readFile(resolve(oldRoot,'bridge-contact-evidence.json'));
need(digest(baselineBytes)===fit.bridgeEvidenceSHA256,'exact R95 source');
const baseline=JSON.parse(baselineBytes);
const provenance=await read(root,'scenery-provenance.json'),receipt=await read(root,'capture-receipt.json');
need(receipt.schema==='nyc-v15-survey-bridge-fit-capture.v1'&&receipt.fitPlanSHA256===digest(fitBytes)&&
     receipt.admission==='held-not-shipping'&&
     JSON.stringify(provenance)===JSON.stringify(baseline.provenance)&&
     JSON.stringify(receipt.originalProvenance)===JSON.stringify(provenance)&&
     digest(await readFile(resolve(root,'scenery.js')))===receipt.candidateBundleSHA256,'capture identity');
for(const [name,pin] of Object.entries(receipt.inputs))
  need(digest(await readFile(resolve('Tools/WorldCompiler',name)))===pin,'capture recipe identity');
await import(pathToFileURL(resolve(root,'scenery.js')).href);
const capture=globalThis.nycCaptureScenery();
const pack=buildStaticPack(capture,provenance,64,sourceTriangleLimit('scenery'),false,2);
const evidence=evidenceFromCapture(capture,provenance,pack);
pack.index.bridgeContactEvidence=evidence.receipt;
verifyBridgeContactEvidence(evidence.bytes,pack);
const geom=b=>JSON.stringify(b.parts.map(p=>p.triangles.map(({tri,rgb})=>({tri,rgb}))));
const cells=new Map(),routes=[],reports=[];
let untouched=0,total=0,changedTriangles=0;
function localTriangle(clip){
  return clip.tri.map(p=>[Math.fround(Math.max(0,Math.min(64,p[0]-clip.x*64))),Math.fround(p[1]),
    Math.fround(Math.max(0,Math.min(64,p[2]-clip.z*64)))]);
}
function contactTriangle(t){
  const [a,b,c]=t,u=b.map((n,i)=>n-a[i]),v=c.map((n,i)=>n-a[i]);
  const nx=u[1]*v[2]-u[2]*v[1],ny=u[2]*v[0]-u[0]*v[2],nz=u[0]*v[1]-u[1]*v[0];
  return ny>1e-7&&Math.hypot(nx,nz)<=ny*.25+1e-10;
}
for(const b of evidence.data.bridges){
  const previous=baseline.bridges.find(p=>p.id===b.id);
  need(previous,'baseline bridge identity');
  if(!compact[b.id]){
    need(geom(previous)===geom(b),'unrelated bridge changed '+b.id);
    untouched++;continue;
  }
  const spec=fit.bridges.find(p=>p.id===b.id),table=tables[b.id],f=compact[b.id];
  need(b.segments===previous.segments&&b.width===previous.width&&b.maxGrade<=.200001&&
       b.seamMax.spatial<=.002&&b.steepSegments===0,'target source geometry/grade');
  const id=b.id==='brooklyn'?1:2;
  routes.push({id,points:table.points});
  let changed=0,unchangedSegments=0,fragments=0,maxXzDrift=0,maxYError=0;
  for(let k=0;k<b.parts.length;k++){
    const part=b.parts[k],old=previous.parts[k];
    need(part.segment===old.segment&&part.triangles.length===2&&old.triangles.length===2,'source segment order');
    let affected=false;
    for(let j=0;j<2;j++){
      const t=part.triangles[j],oldT=old.triangles[j];
      need(t.rgb===oldT.rgb,'source material RGB');
      let triangleChanged=false;
      for(let v=0;v<3;v++){
        const p=t.tri[v],q=oldT.tri[v];
        const xz=Math.hypot(p[0]-q[0],p[2]-q[2]);
        const distAt=(u)=>Math.hypot(p[0]-table.points[u][0],p[2]-table.points[u][2]);
        // On the two shared station edges, lateral offset is the half width.
        // Select the closer endpoint (along distance separates the other).
        const idx=distAt(k)<distAt(k+1)?k:k+1;
        const expected=profileCorrection(idx/b.segments,f.length,f);
        const err=Math.abs(p[1]-q[1]-expected);
        need(xz<1e-7&&err<1e-6,'candidate changed source station/vertical fit');
        maxXzDrift=Math.max(maxXzDrift,xz);maxYError=Math.max(maxYError,err);
        if(Math.abs(expected)>1e-7)triangleChanged=true;
        else need(p[1]===q[1],'unchanged structural vertex altered');
      }
      if(triangleChanged){changed++;affected=true;}
      for(const clip of splitTriangle(t.tri,64)){
        const local=localTriangle(clip);
        need(contactTriangle(local),'unqualified emitted contact fragment');
        const key=clip.x+','+clip.z,c=cells.get(key)??{x:clip.x,z:clip.z,rows:[]};
        c.rows.push([id,part.segment,...local.flat()]);
        need(c.rows.length<=2048&&++total<=60000,'native fixture budget');
        cells.set(key,c);fragments++;
      }
    }
    if(!affected)unchangedSegments++;
  }
  changedTriangles+=changed;
  need(unchangedSegments>0&&changed>0&&
       Math.abs(b.start[1]-spec.terminalFits.start.endpointRise)<1e-6&&
       Math.abs(b.end[1]-spec.terminalFits.end.endpointRise)<1e-6,'terminal or unchanged span proof');
  reports.push({id:b.id,segments:b.segments,changedUpperTriangles:changed,
    unchangedUpperSegments:unchangedSegments,maxXzDrift,maxYError,
    beforeGrade:previous.maxGrade,afterGrade:b.maxGrade,maximumSeam:b.seamMax.spatial,
    start:b.start,end:b.end,contactFragments:fragments});
}
need(untouched===4&&reports.length===2&&total>0,'target and unchanged bridge census');
const sorted=[...cells.values()].sort((a,b)=>a.x-b.x||a.z-b.z);
const lines=['NYC_BRIDGE_FIXTURE_V1',String(sorted.length)];
for(const c of sorted){lines.push([c.x,c.z,c.rows.length].join(' '));for(const row of c.rows)lines.push(row.join(' '));}
lines.push(String(routes.length));
for(const route of routes){
  lines.push([route.id,route.points.length].join(' '));
  for(const point of route.points)lines.push(point.join(' '));
}
const fixture=Buffer.from(lines.join('\n')+'\n');
const finished={schema:'nyc-v15-survey-bridge-fit-visual-receipt.v1',admission:'held-not-shipping',
  datumHypothesis:fit.datumHypothesis,fitPlanSHA256:digest(fitBytes),baselineEvidenceSHA256:digest(baselineBytes),
  geometrySHA256:pack.index.binarySHA256,materialSHA256:digest(pack.materialBinary),
  attributeSHA256:digest(pack.attributeBinary),evidenceSHA256:evidence.receipt.sha256,
  fixtureSHA256:digest(fixture),sourceTriangles:pack.index.sourceCount,visualFragments:pack.index.fragments,
  unchangedOtherUpperDecks:untouched,changedUpperTriangles:changedTriangles,
  contactFragments:total,contactCells:cells.size,reports,blockers:fit.blockers};
await writeFile(resolve(root,'bridge-contact-evidence.json'),evidence.bytes);
await writeFile(resolve(root,'native-contact-fixture.txt'),fixture);
await writeFile(resolve(root,'visual-receipt.json'),JSON.stringify(finished)+'\n');
console.log('BRIDGE_SURVEY_FIT_VISUAL '+JSON.stringify(finished));
