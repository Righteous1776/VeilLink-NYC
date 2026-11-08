import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const base=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const read=p=>fs.readFileSync(path.join(base,p),'utf8');

test('the native app shows meaningful loading states and handles failed local WKWebView navigation',()=>{
  const view=read('Apps/NYC-iOS/NYCWebView.swift');
  const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
  const screen=read('Apps/NYC-iOS/NYCGameScreen.swift');
  assert.match(view,/didFailProvisionalNavigation/);
  assert.match(view,/webViewWebContentProcessDidTerminate/);
  assert.match(view,/nyc\.stage/);
  assert.match(view,/nyc\.failure/);
  assert.match(bridge,/startupError/);
  assert.match(bridge,/navigationFinished/);
  assert.match(bridge,/func reload\(\)/);
  assert.match(screen,/startupPanel/);
  assert.match(screen,/Color\.black\.ignoresSafeArea\(\)/);
  assert.match(screen,/复制诊断/);
  assert.match(screen,/重新加载/);
});

test('diagnostics bootstrap captures errors before the city script and keeps runtime offline',()=>{
  const boot=read('Runtime/startup-diagnostics.js');
  const builder=read('Scripts/build-offline.mjs');
  const scene=read('Engine/Scene/js/main.js');
  assert.match(boot,/addEventListener\('error'/);
  assert.match(boot,/addEventListener\('unhandledrejection'/);
  assert.match(boot,/nyc\.failure/);
  assert.match(builder,/Runtime','startup-diagnostics\.js/);
  assert.match(scene,/renderer-initializing/);
  assert.match(scene,/first-frame-wait/);
  assert.match(scene,/__NYC_BOOT_REPORT__\?\.failure/);
  assert.doesNotMatch(boot,/fetch\s*\(|XMLHttpRequest|navigator\.sendBeacon/);
});

test('built offline city embeds diagnostics before the giant engine script', {skip:!fs.existsSync(path.join(base,'Build/City/index.html'))},()=>{
  const html=read('Build/City/index.html');
  assert.match(html,/__NYC_BOOT_REPORT__/);
  assert.match(html,/renderer-initializing/);
  const bootstrap=html.indexOf('html-bootstrap');
  const engine=html.indexOf('three/build/three.core.js');
  assert.ok(bootstrap>=0 && engine>bootstrap, 'diagnostics must initialize before the engine bundle');
  assert.doesNotMatch(html,/<script\b[^>]*\bsrc\s*=/i);
});

test('iOS 15 render startup probes WebGL2 without dropping NYC scene fidelity',()=>{
  const main=read('Engine/Scene/js/main.js');
  const css=read('Runtime/mobile.css');
  assert.match(main,/getContext\('webgl2'\)/);
  assert.match(main,/forceWebGL: forceWebGL2/);
  assert.match(css,/#05070a/);
  assert.doesNotMatch(main,/renderer\.setPixelRatio\(0\./);
});
