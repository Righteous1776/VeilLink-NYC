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
 assert.match(bridge,/blackBox\.snapshot\("startup-failure"/);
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
