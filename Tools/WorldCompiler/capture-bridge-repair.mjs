// Separate build-only candidate; do not overwrite R94's NativeWorld or
// change the default capture recipe. Reuse its exact scene/attribute emitter
// by a strict, two-anchor specialization, with the original imported files
// unchanged. This is a non-shipping engineering candidate.
import {build} from 'esbuild';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import {planAllRepairs,sampleProfile,stationTables,canonicalizeBridgeVertex} from './bridge-approach-repair.mjs';
const output=resolve('Build/V15BridgeRepairCapture');
const sourcePath=resolve('Tools/WorldCompiler/capture-scenery.mjs');
const plans=planAllRepairs();
await mkdir(output,{recursive:true});
const original=await readFile(sourcePath,'utf8');
let specialized=original;
function replace(a,b){
  if(specialized.split(a).length!==2)throw Error('bridge candidate capture anchor '+a);
  specialized=specialized.replace(a,b);
}
replace("import {injectBridgeContactIdentity,recordBridgeContact} from './bridge-contact-source.mjs';",
  "import {injectBridgeContactIdentity,recordBridgeContact} from './bridge-contact-source.mjs';\n"+
  "import {injectBridgeApproachRepair} from './bridge-approach-repair.mjs';");
replace("output=resolve('Build/V8Capture')","output=resolve('Build/V15BridgeRepairCapture')");
replace("let raw=injectBridgeContactIdentity(await readFile(args.path,'utf8'));",
  "let raw=injectBridgeApproachRepair(injectBridgeContactIdentity(await readFile(args.path,'utf8')));");
// Feed exact shared cross sections to the actual emitted native visual
// vertices, after proving they differ from the authored instance by <=4mm.
const browserAnchor='    const recordBridgeContact = ${recordBridgeContact.toString()};';
replace(browserAnchor,browserAnchor+'\n    const bridgeStationTables='+JSON.stringify(stationTables(plans))+
  ';\n    const canonicalizeBridgeVertex='+canonicalizeBridgeVertex.toString()+';');
const vertexAnchor='              p.fromBufferAttribute(pos,vertexIndex).applyMatrix4(world);';
replace(vertexAnchor,vertexAnchor+'\n              canonicalizeBridgeVertex(contact,pos,vertexIndex,p,bridgeStationTables);');
const driver=resolve(output,'candidate-capture-driver.mjs');
await build({stdin:{contents:specialized,resolveDir:dirname(sourcePath),sourcefile:'candidate-capture-driver.mjs'},
  platform:'node',format:'esm',bundle:true,packages:'external',target:'node22',outfile:driver});
await import(pathToFileURL(driver).href);
const digest=bytes=>createHash('sha256').update(bytes).digest('hex');
const originalProvenance=JSON.parse(await readFile(resolve(output,'scenery-provenance.json'),'utf8'));
const metadata={schema:'nyc-bridge-repair-candidate.v1',admission:'held-not-shipping',originalProvenance,
  captureSHA256:digest(original),patchSHA256:digest(await readFile(resolve('Tools/WorldCompiler/bridge-approach-repair.mjs'))),
  plan:plans.map(p=>({...p,sampledGrade:sampleProfile(p).maxGrade})),
  blockers:['surveyed-road-and-sidewalk-landings','expanded-building-and-world-exclusions','height-aware-obstacles','wheel-and-foot-traversal','device-render-parity']};
await writeFile(resolve(output,'bridge-repair-plan.json'),JSON.stringify(metadata)+'\n');
console.log('BRIDGE_REPAIR_CAPTURE_BUNDLE '+JSON.stringify(plans.map(p=>({id:p.id,extensionStart:p.extensionStart,extensionEnd:p.extensionEnd,peakGrade:p.peakGrade}))));
