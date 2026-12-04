import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const read = p => fs.readFileSync(p,'utf8');
test('black box is native and captures failures before engine startup', () => {
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 const box=read('Apps/NYC-iOS/NYCBlackBox.swift');
 assert.ok(web.indexOf('source: diagnostics') < web.indexOf('let webView = WKWebView'));
 assert.match(web,/document-start/);
 assert.match(web,/unhandled-rejection/);
 assert.match(bridge,/private let blackBox = NYCBlackBox\(\)/);
 assert.match(bridge,/blackBox\.snapshot\(reachedReady \? "runtime-failure" : "startup-failure"/);
 assert.match(box,/applicationSupportDirectory/);
 assert.match(box,/try handle\.synchronize\(\)/);
 assert.match(box,/dropFirst\(4\)/);
});
test('native export is available before ready and after failure', () => {
 const s=read('Apps/NYC-iOS/NYCGameScreen.swift');
 assert.match(s,/if !bridge\.ready && bridge\.startupError == nil/);
 assert.match(s,/导出完整黑匣子/);
 assert.match(s,/UIActivityViewController\(activityItems: \[url\]/);
 const m=read('Engine/Scene/js/main.js');
 for(const marker of ['renderer-capabilities','first-frame-config','first-frame-complete','engine-failure'])
   assert.ok(m.includes(marker),marker);
});

test('CI exercises actual native export and relaunch instead of only checking source', () => {
 const w=read('.github/workflows/ios.yml');
 const b=read('Apps/NYC-iOS/NYCGameBridge.swift');
 assert.match(w,/--nyc-blackbox-self-test/);
 assert.match(w,/verify-black-box-export\.py export/);
 assert.match(w,/verify-black-box-export\.py relaunch/);
 assert.match(b,/startup-heartbeat/);
 assert.match(b,/#if DEBUG\s+func runBlackBoxSelfTest/);
});
