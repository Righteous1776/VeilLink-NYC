import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
test('original city manifest covers 69 files with SHA-1 hashes',()=>{
 const lines=fs.readFileSync(path.join(root,'Scripts','source-manifest.tsv'),'utf8').trim().split('\n');
 assert.equal(lines.length,69);
 for(const line of lines)assert.match(line,/^[^|]+\|[0-9a-f]{40}\|\d+$/);
});
test('No scene fidelity reduction in our offline packaging sources',()=>{
 for(const p of ['Scripts/build-offline.mjs','Runtime/mobile.css']){
  const x=fs.readFileSync(path.join(root,p),'utf8');
  assert.doesNotMatch(x,/pixelRatio\s*\(\s*0\./);
  assert.doesNotMatch(x,/renderScale\s*=\s*0\./);
 }
});
test('After build, HTML must contain embedded shader engine and no CDN script', {skip:!fs.existsSync(path.join(root,'Build','City','index.html'))},()=>{
 const html=fs.readFileSync(path.join(root,'Build','City','index.html'),'utf8');
 assert.match(html,/WebGPURenderer/);
 assert.match(html,/VeilLinkNYC/);
 assert.doesNotMatch(html,/<script[^>]+src=/i);
 assert.doesNotMatch(html,/cdn\.jsdelivr\.net|fonts\.googleapis\.com/i);
});
