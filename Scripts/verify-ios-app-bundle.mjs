/** Validate the actual compiled iOS simulator .app resources.
 * This is a binary packaging gate, NOT a physical-device or signed IPA test.
 */
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import assert from 'node:assert/strict';
import {validateEnvironmentPack} from './environment-pack.mjs';

const appPath = process.argv[2];
if (!appPath) throw new Error('Usage: node Scripts/verify-ios-app-bundle.mjs <path-to-app>');
const app = path.resolve(appPath);
const root = process.cwd();
const sha256 = data => crypto.createHash('sha256').update(data).digest('hex');
const readJSON = async p => JSON.parse(await fs.readFile(p, 'utf8'));
const catalog = await readJSON(path.join(root, 'Assets/NYC/Boroughs/manifest.json'));
const manifest = await readJSON(path.join(root, 'Assets/City/manifest.json'));
assert.equal(catalog.regions.length, 5);
assert.deepEqual(manifest.bundledRegions, ['manhattan', 'brooklyn', 'queens', 'bronx', 'staten-island']);

async function verifyFile(relativeSource, relativeDest, expectedSHA256) {
  const source = await fs.readFile(path.join(root, relativeSource));
  const bundled = await fs.readFile(path.join(app, relativeDest));
  assert.ok(source.equals(bundled), relativeDest + ': IPA resource differs from checked-in source');
  assert.equal(sha256(bundled), expectedSHA256, relativeDest + ': checksum mismatch');
  return bundled.length;
}
const cityBytes = await verifyFile('Assets/City/index.html', 'City/index.html', manifest.cityBundleSHA256);
for (const borough of catalog.regions) {
  await verifyFile(
    'Assets/NYC/Boroughs/' + borough.id + '.json',
    'Boroughs/' + borough.id + '.json',
    borough.sha256
  );
}
if(manifest.environment){
  const result=await validateEnvironmentPack(path.join(app,'City/Environment'),root);
  assert.equal(result.bytes,manifest.environment.bytes);
  await verifyFile('Assets/City/Environment/manifest.json','City/Environment/manifest.json',manifest.environment.sha256);
  for(const [name,entry] of Object.entries(result.manifest.files)){
    await verifyFile('Assets/City/Environment/'+name,'City/Environment/'+name,entry.sha256);
  }
}else if(process.env.NYC_REQUIRE_ENVIRONMENT==='1')throw Error('App missing required offline HDR pack');
const world = await fs.readFile(path.join(app, 'City/index.html'), 'utf8');
for (const forbidden of [/<script[^>]+src\s*=/i, /cdn\.jsdelivr\.net/i, /fonts\.googleapis\.com/i]) {
  assert.doesNotMatch(world, forbidden);
}
console.log(JSON.stringify({
  result: 'PASS',
  product: 'unsigned iOS simulator .app',
  localWorldBytes: cityBytes,
  citySHA256: manifest.cityBundleSHA256,
  boroughsVerified: catalog.regions.map(x => x.id),
  runtimeCDN: false,
  signedIPA: false,
  physicalDeviceTested: false
}, null, 2));
