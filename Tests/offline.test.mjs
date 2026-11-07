import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
test('iOS 15 deployment target, WebGL2 fallback, mobile touch action wiring',()=>{
  const project=fs.readFileSync(path.join(root,'project.yml'),'utf8');
  const shell=fs.readFileSync(path.join(root,'Apps/NYC-iOS/NYCWebView.swift'),'utf8');
  const entry=fs.readFileSync(path.join(root,'Engine/Scene/js/main.js'),'utf8');
  const touch=fs.readFileSync(path.join(root,'Engine/Scene/js/touch-controls.js'),'utf8');
  const html=fs.readFileSync(path.join(root,'Engine/Scene/index.html'),'utf8');
  const build=fs.readFileSync(path.join(root,'Scripts/build-offline.mjs'),'utf8');
  assert.match(project,/IPHONEOS_DEPLOYMENT_TARGET: "15\.0"/);
  assert.match(shell,/__NYC_FORCE_WEBGL2__/);
  assert.match(entry,/forceWebGL: forceWebGL2/);
  assert.match(build,/safari15/);
  for(const action of ['horn','reset','camera','map']) {
    assert.ok(html.includes('data-touch-tap="'+action+'"'));
    assert.ok(touch.includes(action+':'));
  }
});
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
