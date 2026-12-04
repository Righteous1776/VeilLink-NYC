/**
 * Materialize the complete previously bundled NYC world as checked-in iOS
 * application resources, plus five geographic borough packs.
 * This operation is a BUILD-TIME packaging step; no runtime downloads occur.
 *
 * Source of all polygons: the immutable NYC/OSM data already in Engine/Scene.
 * Manhattan is detailed; other boroughs remain original procedural geometry.
 * Do not call the borough polygons additional high-detail 3D models.
 */
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {GEO} from '../Engine/Scene/js/nyc-geodata.js';
import {validateEnvironmentPack} from './environment-pack.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const offlineDir = path.join(root, 'Build', 'City');
const pinnedCityDir = path.join(root, 'Assets', 'City');
const packDir = path.join(root, 'Assets', 'NYC', 'Boroughs');
const verify = process.argv.includes('--verify');
const hash = data => crypto.createHash('sha256').update(data).digest('hex');
const serialize = value => Buffer.from(JSON.stringify(value, null, 2) + '\n');

const boroughs = [
  { id: 'manhattan', name: 'Manhattan', zh: '曼哈顿', detail: 'high-detail-core-and-procedural-upper', polygons: [GEO.manhattan, GEO.upperManhattan] },
  { id: 'brooklyn', name: 'Brooklyn', zh: '布鲁克林', detail: 'procedural', polygons: GEO.boroughs.brooklyn },
  { id: 'queens', name: 'Queens', zh: '皇后区', detail: 'procedural', polygons: GEO.boroughs.queens },
  { id: 'bronx', name: 'The Bronx', zh: '布朗克斯', detail: 'procedural', polygons: GEO.boroughs.bronx },
  { id: 'staten-island', name: 'Staten Island', zh: '史泰登岛', detail: 'procedural', polygons: GEO.boroughs.statenIsland }
];
const geoSource = await fs.readFile(path.join(root, 'Engine', 'Scene', 'js', 'nyc-geodata.js'));
const sourceSHA256 = hash(geoSource);

async function save(filename, bytes) {
  if (verify) {
    const existing = await fs.readFile(filename);
    if (!existing.equals(bytes)) throw new Error('Pinned offline asset is stale: ' + path.relative(root, filename));
  } else {
    await fs.mkdir(path.dirname(filename), {recursive: true});
    await fs.writeFile(filename, bytes);
  }
}

const html = await fs.readFile(path.join(offlineDir, 'index.html'));
const htmlText = html.toString('utf8');
if (!htmlText.includes('WebGPURenderer') || !htmlText.includes('VeilLinkNYC')) {
  throw new Error('The city engine was not embedded into the offline HTML.');
}
if (/<script\b[^>]*\bsrc\s*=/i.test(htmlText) ||
    /<link\b[^>]*\bhref\s*=\s*["']https?:\/\//i.test(htmlText) ||
    /https?:\/\/cdn\.jsdelivr\.net|https?:\/\/fonts\.(?:googleapis|gstatic)\.com/i.test(htmlText)) {
  throw new Error('External runtime script or stylesheet found in offline HTML.');
}

for (const marker of ['manhattan', 'brooklyn', 'queens', 'bronx', 'statenIsland']) {
  if (!htmlText.includes(marker)) throw new Error('Missing city region from bundle: ' + marker);
}
const worldSHA256 = hash(html);
const catalog = [];

for (const entry of boroughs) {
  if (!Array.isArray(entry.polygons) || entry.polygons.length === 0) {
    throw new Error('Missing polygon data for ' + entry.name);
  }
  const points = [];
  for (const ring of entry.polygons) {
    if (!Array.isArray(ring) || ring.length < 6 || ring.length % 2 !== 0 ||
        !ring.every(x => typeof x === 'number' && Number.isFinite(x))) {
      throw new Error('Invalid geographic ring: ' + entry.name);
    }
    for (let i = 0; i < ring.length; i += 2) points.push([ring[i], ring[i + 1]]);
  }
  const x = points.map(p => p[0]);
  const z = points.map(p => p[1]);
  const packageObject = {
    schema: 'veillink-nyc-borough.v1',
    id: entry.id,
    name: entry.name,
    name_zh: entry.zh,
    detailLevel: entry.detail,
    geometryType: '2D-shoreline-polygons',
    frame: GEO.frame,
    source: 'Engine/Scene/js/nyc-geodata.js',
    sourceSHA256,
    polygons: entry.polygons
  };
  const data = serialize(packageObject);
  const name = entry.id + '.json';
  await save(path.join(packDir, name), data);
  catalog.push({
    id: entry.id,
    name: entry.name,
    name_zh: entry.zh,
    detailLevel: entry.detail,
    sourcePath: 'Assets/NYC/Boroughs/' + name,
    sha256: hash(data),
    bytes: data.length,
    rings: entry.polygons.length,
    vertices: points.length,
    boundsMeters: { minX: Math.min(...x), minZ: Math.min(...z), maxX: Math.max(...x), maxZ: Math.max(...z) }
  });
}
const catalogJSON = serialize({
  schema: 'veillink-nyc-five-borough-catalog.v1',
  sourceGeoSHA256: sourceSHA256,
  runtime: {
    gameMap: 'Assets/City/index.html',
    sha256: worldSHA256,
    runtimeRequiresInternet: false,
    regionRepresentation: 'All five regions built into HTML at packaging time; JSON is auxiliary editable shoreline data.'
  },
  regions: catalog
});
await save(path.join(packDir, 'manifest.json'), catalogJSON);
const environmentDir = path.join(root,'Build','Environment');
const pinnedEnvironment = path.join(pinnedCityDir,'Environment');
let environment = null;
const hasPack = await fs.access(path.join(environmentDir,'manifest.json')).then(()=>true,()=>false);
if(hasPack) {
  const result=await validateEnvironmentPack(environmentDir,root);
  for(const name of [...Object.keys(result.manifest.files),'manifest.json']){
    await save(path.join(pinnedEnvironment,name),await fs.readFile(path.join(environmentDir,name)));
  }
  environment={format:result.manifest.format,bytes:result.bytes,files:144,sha256:hash(await fs.readFile(path.join(environmentDir,'manifest.json')))};
} else if(process.env.NYC_REQUIRE_ENVIRONMENT==='1') {
  throw Error('Required precomputed HDR environment missing');
} else {
  const exists=await fs.access(pinnedEnvironment).then(()=>true,()=>false);
  if(exists)throw Error('Stale pinned HDR directory; rebuild matching environment pack before pinning');
}
const prior = JSON.parse(await fs.readFile(path.join(offlineDir, 'manifest.json'), 'utf8'));
await save(path.join(pinnedCityDir, 'index.html'), html);
await save(path.join(pinnedCityDir, 'manifest.json'), serialize({
  ...prior,
  environment,
  runtimeRequiresInternet: false,
  bundledRegions: catalog.map(c => c.id),
  cityBundleSHA256: worldSHA256,
  geographicCatalog: '../NYC/Boroughs/manifest.json',
  fidelity: 'Original source geometry and effects; no mobile-only detail reduction introduced',
  actualDeviceGPUVerified: false,
  multiplayerImplemented: false,
  signedIPA: false
}));
console.log(JSON.stringify({mode: verify ? 'verified' : 'pinned', regions: catalog.length, htmlBytes: html.length, htmlSHA256: worldSHA256, geoSourceSHA256: sourceSHA256, polygonPoints: catalog.reduce((a, b) => a + b.vertices, 0)}, null, 2));