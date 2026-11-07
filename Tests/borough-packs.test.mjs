import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import crypto from 'node:crypto';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {GEO} from '../Engine/Scene/js/nyc-geodata.js';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const asset = (...p) => path.join(root, 'Assets', ...p);
const sha256 = value => crypto.createHash('sha256').update(value).digest('hex');
const ids=['manhattan', 'brooklyn', 'queens', 'bronx', 'staten-island'];

test('all five boroughs are present in the local original geodata', () => {
 assert.ok(GEO.manhattan.length>500);
 assert.ok(GEO.upperManhattan.length>100);
 for(const key of ['brooklyn', 'queens', 'bronx', 'statenIsland'])
   assert.ok(GEO.boroughs[key]?.length>0, key);
});

test('each prepacked borough is locally accessible and hash verified', () => {
 const manifest=JSON.parse(fs.readFileSync(asset('NYC','Boroughs','manifest.json')));
 assert.deepEqual(manifest.regions.map(x=>x.id),ids);
 const geo=fs.readFileSync(path.join(root,'Engine','Scene','js','nyc-geodata.js'));
 assert.equal(manifest.sourceGeoSHA256,sha256(geo));
 for(const region of manifest.regions){
  const raw=fs.readFileSync(asset('NYC','Boroughs',region.id+'.json'));
  assert.equal(raw.length, region.bytes);
  assert.equal(sha256(raw),region.sha256);
  const p=JSON.parse(raw);
  assert.equal(p.id,region.id);
  assert.equal(p.geometryType,'2D-shoreline-polygons');
  assert.equal(p.polygons.length,region.rings);
  assert.equal(p.sourceSHA256,manifest.sourceGeoSHA256);
 }
});
test('checked-in offline HTML includes Five Boroughs and bundled JS/TSL without network links',()=>{
 const data=fs.readFileSync(asset('City','index.html'));
 const html=data.toString('utf8');
 const manifest=JSON.parse(fs.readFileSync(asset('City','manifest.json'),'utf8'));
 assert.equal(manifest.cityBundleSHA256,sha256(data));
 assert.deepEqual(manifest.bundledRegions,ids);
 for(const k of ['manhattan','brooklyn','queens','bronx','statenIsland'])assert.ok(html.includes(k),k);
 assert.match(html,/WebGPURenderer/);
 assert.doesNotMatch(html,/<script\b[^>]*\bsrc\s*=/i);
 assert.doesNotMatch(html,/<link\b[^>]*\bhref\s*=\s*["']https?:\/\//i);
 assert.doesNotMatch(html,/cdn\.jsdelivr\.net|fonts\.googleapis\.com|fonts\.gstatic\.com/i);
 assert.equal(manifest.runtimeRequiresInternet,false);
});
