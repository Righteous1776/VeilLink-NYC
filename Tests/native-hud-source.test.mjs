import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const read = p => fs.readFileSync(p,'utf8');
test('IPA owns its native overlay and keeps WebView as renderer only',()=>{
 const app=read('Apps/NYC-iOS/VeilLinkNYCApp.swift');
 const hud=read('Apps/NYC-iOS/NYCGameScreen.swift');
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 assert.match(app,/NYCGameScreen\(\)/);
 assert.match(hud,/NYCWebView\(bridge: bridge\)/);
 assert.match(hud,/SteeringPad/);
 assert.match(hud,/GlassTap/);
 assert.match(hud,/HoldGlassButton/);
 assert.match(hud,/map\.fill/);
 assert.match(hud,/bridge\.hold\("forward"/);
 assert.match(hud,/bridge\.hold\("backward"/);
 assert.match(web,/__NYC_NATIVE_GAME_UI__/);
});
test('minimap top-left, menu top-right, no duplicate HTML buttons in IPA mode',()=>{
 const css=read('Runtime/mobile.css');
 assert.match(css,/body\.native-game-ui \.hud-bottom-left/);
 assert.match(css,/top: calc\(max\(8px, env\(safe-area-inset-top\)\)/);
 assert.match(css,/body\.native-game-ui\.touch-enabled \.radar/);
 assert.match(css,/body\.native-game-ui #touch-controls/);
 assert.match(css,/rgba\(8,14,22,\.52\)/);
});

test('independent iOS app packages local five-borough data and uses translucent native pedals',()=>{
 const project=read('project.yml');
 const hud=read('Apps/NYC-iOS/NYCGameScreen.swift');
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 assert.match(project,/IPHONEOS_DEPLOYMENT_TARGET: "15\.0"/);
 assert.match(project,/path: Assets\/City/);
 assert.match(project,/path: Assets\/NYC\/Boroughs/);
 assert.match(hud,/\.ultraThinMaterial/);
 assert.match(hud,/SteeringPad\(size:/);
 assert.match(hud,/HoldGlassButton\(symbol: "arrow\.down"/);
 assert.match(hud,/HoldGlassButton\(symbol: "arrow\.up"/);
 assert.match(bridge,/window\.VeilLinkNYCGame\.command/);
 assert.doesNotMatch(bridge,/CryptoKit|CoreBluetooth|URLSession|NWConnection/);
});
