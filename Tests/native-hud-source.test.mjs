import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const read = p => fs.readFileSync(p,'utf8');
test('native overlay remains available but original city UI is the default',()=>{
 const app=read('Apps/NYC-iOS/VeilLinkNYCApp.swift');
 const hud=read('Apps/NYC-iOS/NYCGameScreen.swift');
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 assert.match(app,/NYCGameScreen\(\)/);
 assert.match(hud,/NYCWebView\(bridge: bridge, nativeHUDEnabled: nativeHUDEnabled\)/);
 assert.match(hud,/UserDefaults\.standard\.bool\(forKey: "NYCNativeHUDOptIn"\)/);
 assert.match(hud,/if nativeHUDEnabled/);
 assert.match(web,/nativeHUDEnabled \? "true" : "false"/);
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

test('touch controls reset after background, map and mode switches, only after render ready',()=>{
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 const hud=read('Apps/NYC-iOS/NYCGameScreen.swift');
 const main=read('Engine/Scene/js/main.js');
 assert.match(bridge,/inputResetID \+= 1/);
 assert.match(hud,/\.id\(bridge\.inputResetID\)/);
 assert.match(hud,/UIApplication\.didBecomeActiveNotification/);
 assert.match(hud,/UIApplication\.willResignActiveNotification/);
 assert.match(hud,/\.disabled\(!bridge\.ready\)/);
 const readyAt=main.indexOf('nativeGameHost?.ready(');
 const firstFrameAt=main.indexOf("markInit('firstFrame')");
 assert.ok(readyAt>firstFrameAt, 'native controls must not activate before first GPU frame');
 assert.match(main,/typeof queue\.onSubmittedWorkDone === 'function'/);
 assert.match(main,/Promise\.resolve\(\)/);
});

test('landscape touch preserves original radar, branding and mode UI',()=>{
 const css=read('Runtime/mobile.css');
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 assert.match(css,/Original HUD on iPhone: additive layout changes only/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.radar \{/);
 assert.match(css,/display: block !important/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.hud-bottom-left \{/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.mode-btn \{/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.brand > \.mta-bullet/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.gauge \{/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.toolbar \{/);
 assert.match(css,/overflow-x: auto/);
 assert.match(css,/@media \(orientation: landscape\) and \(max-height: 400px\)/);
 assert.match(css,/body\.touch-enabled:not\(\.native-game-ui\) \.hud-bottom-right \{\s*display: block !important/);
 assert.match(css,/@media \(orientation: portrait\) and \(max-width: 650px\)/);
 assert.match(web,/pinchGestureRecognizer\?\.isEnabled = false/);
});
