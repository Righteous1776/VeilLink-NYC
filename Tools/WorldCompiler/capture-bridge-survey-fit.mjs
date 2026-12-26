// Separate R97 candidate. R95 sources, receipts, NativeWorld and default app
// are never modified. The output directory also contains the pinned fit plan.
import {build} from 'esbuild';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import {verifyFitPlan,fitStationTables} from './bridge-survey-fit.mjs';
const output=resolve('Build/R97Fit'),sourcePath=resolve('Tools/WorldCompiler/capture-scenery.mjs');
const digest=b=>createHash('sha256').update(b).digest('hex');
const planBytes=await readFile(resolve(output,'fit-plan.json')),plan=JSON.parse(planBytes);
const compact=verifyFitPlan(plan),tables=fitStationTables(plan);
await mkdir(output,{recursive:true});
const original=await readFile(sourcePath,'utf8');
let specialized=original;
function replace(a,b){
  if(specialized.split(a).length!==2)throw Error('survey bridge capture anchor '+a);
  specialized=specialized.replace(a,b);
}
replace("import {injectBridgeContactIdentity,recordBridgeContact} from './bridge-contact-source.mjs';",
  "import {injectBridgeContactIdentity,recordBridgeContact} from './bridge-contact-source.mjs';\n"+
  "import {injectBridgeApproachRepair} from './bridge-approach-repair.mjs';\n"+
  "import {injectSurveyFit} from './bridge-survey-fit.mjs';");
replace("output=resolve('Build/V8Capture')","output=resolve('Build/R97Fit')");
replace("let raw=injectBridgeContactIdentity(await readFile(args.path,'utf8'));",
  "let raw=injectSurveyFit(injectBridgeApproachRepair(injectBridgeContactIdentity(await readFile(args.path,'utf8'))), "+
  JSON.stringify(compact)+");");
const browserAnchor='    const recordBridgeContact = ${recordBridgeContact.toString()};';
replace(browserAnchor,browserAnchor+'\n    const bridgeStationTables='+JSON.stringify(tables)+
  ';\n    const canonicalizeBridgeVertex='+ (await import('./bridge-approach-repair.mjs')).canonicalizeBridgeVertex.toString()+';');
const vertexAnchor='              p.fromBufferAttribute(pos,vertexIndex).applyMatrix4(world);';
replace(vertexAnchor,vertexAnchor+'\n              canonicalizeBridgeVertex(contact,pos,vertexIndex,p,bridgeStationTables);');
const driver=resolve(output,'candidate-capture-driver.mjs');
await build({stdin:{contents:specialized,resolveDir:dirname(sourcePath),sourcefile:'survey-fit-capture-driver.mjs'},
  platform:'node',format:'esm',bundle:true,packages:'external',target:'node22',outfile:driver});
await import(pathToFileURL(driver).href);
const originalProvenance=JSON.parse(await readFile(resolve(output,'scenery-provenance.json'),'utf8'));
const inputs={};
for(const path of ['capture-scenery.mjs','bridge-approach-repair.mjs','bridge-survey-fit.mjs',
  'capture-bridge-survey-fit.mjs','v15_bridge_survey_fit.py','v15_bridge_landing_source.py'])
  inputs[path]=digest(await readFile(resolve('Tools/WorldCompiler',path)));
await writeFile(resolve(output,'capture-receipt.json'),JSON.stringify({
  schema:'nyc-v15-survey-bridge-fit-capture.v1',admission:'held-not-shipping',
  fitPlanSHA256:digest(planBytes),originalProvenance,inputs,
  candidateBundleSHA256:digest(await readFile(resolve(output,'scenery.js')))
})+'\n');
