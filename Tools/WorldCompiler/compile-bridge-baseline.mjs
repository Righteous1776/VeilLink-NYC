// Rebuild the precise baseline from the original R94 capture before running
// the repair candidate. This writes only engineering evidence under
// Build/V8Capture, never the runtime NativeWorld or an app bundle.
import {readFile,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {buildStaticPack,sourceTriangleLimit} from './static-chunks.mjs';
import {evidenceFromCapture,verifyBridgeContactEvidence} from './bridge-contact-evidence.mjs';
const dir=resolve('Build/V8Capture');
const provenance=JSON.parse(await readFile(resolve(dir,'scenery-provenance.json'),'utf8'));
await import(pathToFileURL(resolve(dir,'scenery.js')).href);
const capture=globalThis.nycCaptureScenery();
const pack=buildStaticPack(capture,provenance,64,sourceTriangleLimit('scenery'),false,2);
const evidence=evidenceFromCapture(capture,provenance,pack);
pack.index.bridgeContactEvidence=evidence.receipt;
verifyBridgeContactEvidence(evidence.bytes,pack);
await writeFile(resolve(dir,'bridge-contact-evidence.json'),evidence.bytes);
await writeFile(resolve(dir,'bridge-contact-receipt.json'),JSON.stringify(evidence.receipt)+'\n');
console.log('BRIDGE_BASELINE_FULL_REPLAY '+JSON.stringify({sourceCount:pack.index.sourceCount,
  visualFragments:pack.index.fragments,visualSHA256:pack.index.binarySHA256,evidenceSHA256:evidence.receipt.sha256}));
