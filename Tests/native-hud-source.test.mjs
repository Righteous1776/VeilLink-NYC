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

test('compact iPhone landscape touch targets avoid the original camera and mode bar',()=>{
 const css=read('Runtime/mobile.css');
 const compact=css.slice(css.indexOf('/* Compact landscape: reserve both bottom corners'));
 assert.ok(compact.length>1000, 'mobile compact layout should exist');
 assert.match(compact,/@media \(orientation: landscape\) and \(max-height: 560px\)/);
 assert.match(compact,/body\.touch-enabled:not\(\.native-game-ui\) #touch-controls \{\s*bottom: max\(6px, env\(safe-area-inset-bottom\)\)/);
 assert.match(compact,/@media \(orientation: landscape\) and \(max-width: 650px\) and \(max-height: 400px\)/);
 assert.match(compact,/grid-template-columns: repeat\(2, 44px\)/);
 assert.match(compact,/body\.touch-enabled:not\(\.native-game-ui\) \.camera-current/);
 assert.match(compact,/body\.touch-enabled:not\(\.native-game-ui\) \.gauge/);
 const hold=css.slice(css.indexOf('/* Hold-to-drive controls'));
 assert.match(hold,/\.touch-action\[data-touch-action\] \{\s*touch-action: none/);
});

test('portrait mobile fallback retains the complete original HUD and canvas gestures',()=>{
 const css=read('Runtime/mobile.css');
 const portrait=css.slice(css.indexOf('/* Portrait is a fallback'));
 assert.ok(portrait.length>500, 'portrait layout should be present');
 assert.match(portrait,/@media \(orientation: portrait\) and \(max-width: 650px\)/);
 for(const component of ['hud-bottom-left','radar','hud-bottom-right','gauge','camera-current','mode-btn']){
   assert.ok(portrait.includes('body.touch-enabled:not(.native-game-ui) .'+component),component+' is preserved');
 }
 assert.match(portrait,/display: block !important/);
 assert.match(portrait,/\.hud-top-right \.toolbar \{[\s\S]*?flex-wrap: nowrap/);
 assert.match(portrait,/\.hud-top-right \.toolbar > \* \{\s*flex-shrink: 0/);
 assert.match(portrait,/\.brand > \.mta-bullet \{\s*display: inline-flex/);
 assert.match(portrait,/\.brand-heading h1 \{\s*display: block/);
 assert.match(portrait,/\.brand-subtitle \{\s*display: block/);
 assert.match(portrait,/\.touch-look-hint \{[\s\S]*?top: calc\(max\(8px, env\(safe-area-inset-top\)\) \+ 270px\)/);
 const camera=read('Engine/Scene/js/cameras.js');
 assert.match(camera,/canvas\.style\.touchAction = 'none'/);
 assert.match(camera,/canvas\.setPointerCapture\(e\.pointerId\)/);
 assert.match(camera,/window\.addEventListener\('blur', clearPointers\)/);
});

test('black-screen recovery preserves city geometry while repairing WebGL2 startup',()=>{
 const main=read('Engine/Scene/js/main.js');
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 assert.match(main,/const reverseDepth = !forceWebGL2/);
 assert.match(main,/reversedDepthBuffer: reverseDepth/);
 assert.match(main,/const drawScene = \(\) => useDirectRender/);
 assert.match(main,/renderer\.render\(scene, cameraSystem\.camera\)/);
 assert.match(main,/renderPipeline\.render\(\)/);
 assert.match(main,/gl\.bindFramebuffer\(gl\.READ_FRAMEBUFFER, null\)/);
 assert.match(main,/black-frame-auto-recovery/);
 assert.match(main,/blankFrames >= 6 && useDirectRender/);
 assert.match(main,/firstFrameReady = true/);
 assert.match(main,/first-frame-pending/);
 assert.match(main,/reportStage\('scene-ready'\)/);
 assert.match(main,/initApp\(\)\.catch\(showBootFailure\)/);
 assert.match(web,/let forceWebGL = major < 26 \? "true" : "false"/);
 assert.match(main,/buildBoroughs\(scene/);
 assert.match(main,/buildCityBlocks\(scene/);
 assert.match(main,/createTrafficSystem\(scene/);
});

test('native iPhone shows copyable diagnostics on WebKit and JS GPU failure',()=>{
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 const screen=read('Apps/NYC-iOS/NYCGameScreen.swift');
 const main=read('Engine/Scene/js/main.js');
 assert.match(web,/kind == "nyc.stage" \|\| kind == "nyc.failure"/);
 assert.match(web,/webViewWebContentProcessDidTerminate/);
 assert.match(web,/didFailProvisionalNavigation/);
 assert.match(bridge,/case "nyc.stage":/);
 assert.match(bridge,/case "nyc.failure":/);
 assert.match(bridge,/func retryInCompatibilityMode\(\)/);
 assert.match(bridge,/__NYC_SAFE_WEBGL__ = true/);
 assert.match(screen,/if let error = bridge.startupError/);
 assert.match(screen,/bridge.retryInCompatibilityMode\(\)/);
 assert.match(screen,/UIPasteboard\.general\.string/);
 assert.match(main,/type: 'nyc.failure'/);
 assert.match(main,/webglcontextlost/);
 assert.match(main,/sessionStorage\.setItem\('nyc-direct-render', '1'\)/);
});

test('WebGL2 black-screen guard never treats an unreadable framebuffer as ready', () => {
 const main=read('Engine/Scene/js/main.js');
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 assert.match(main,/forceWebGL2 && visible === null/);
 assert.match(main,/new ResizeObserver\(synchronizeViewport\)/);
 assert.match(main,/viewportObserver\?\.observe\(container\)/);
 assert.match(main,/if \(!viewportAvailable && !synchronizeViewport\(\)\) return/);
 assert.match(main,/viewportAvailable = Number\.isFinite\(width\) && Number\.isFinite\(height\) && width >= 2 && height >= 2/);
 assert.match(main,/unreadableFrames >= 12/);
 assert.match(main,/gl\.getError\(\) !== gl\.NO_ERROR/);
 assert.match(main,/first-frame-verified/);
 assert.match(main,/webgl2-frame-unverifiable/);
 assert.match(main,/renderer\.setAnimationLoop\(null\)/);
 assert.match(bridge,/func navigationStarted\(\)/);
 assert.match(bridge,/func navigationFinished\(\)/);
 assert.match(bridge,/navigationGeneration == generation/);
 assert.match(bridge,/DispatchQueue\.main\.asyncAfter/);
 assert.match(web,/bridge\.navigationFinished\(\)/);
 assert.match(web,/bridge\.navigationStarted\(\)/);
 assert.match(web,/IPA 内缺少 City\/index\.html/);
});

test('three r187 serial shader precompile keeps original TSL and SSR render path', () => {
 const main=read('Engine/Scene/js/main.js');
 const packageLock=read('package-lock.json');
 assert.match(packageLock,/"three": "0\.187\.0"/);
 assert.match(main,/const COMPILE_POOL = 1;/);
 assert.doesNotMatch(main,/const COMPILE_POOL = 16;/);
 assert.match(main,/await renderer\.compileAsync\(object, cameraSystem\.camera, scene\)/);
 assert.match(main,/shader-compile-warning/);
 assert.match(main,/first-frame-after-shader-warnings/);
 assert.match(main,/renderPipeline\.render\(\)/);
 assert.match(main,/scenePass\.setMRT\(sceneMRT\)/);
 assert.match(main,/createPostProcessing\(renderer/);
 assert.match(main,/buildBoroughs\(scene/);
 assert.match(main,/buildCityBlocks\(scene/);
});

test('iOS 26 A15 full-quality WebGPU selection and WebGL2 diagnostic retry',()=>{
 const main=read('Engine/Scene/js/main.js');
 const web=read('Apps/NYC-iOS/NYCWebView.swift');
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 const css=read('Runtime/mobile.css');
 assert.match(web,/major < 26 \? "true" : "false"/);
 assert.match(web,/webView\.isInspectable = true/);
 assert.match(main,/navigator\.gpu\.requestAdapter\(\{ powerPreference: 'high-performance' \}\)/);
 assert.match(main,/ios26-webgpu-adapter-available/);
 assert.match(main,/ios26-webgpu-init-failed-webgl2-reload/);
 assert.match(main,/ios26-webgpu-backend-fallback-reload/);
 assert.match(main,/webgpu-uncaptured-error/);
 assert.match(main,/webgpu-device-lost/);
 assert.match(main,/renderPipeline\.render\(\)/);
 assert.match(main,/scenePass\.setMRT\(sceneMRT\)/);
 assert.match(main,/const COMPILE_POOL = 1;/);
 assert.match(main,/buildBoroughs\(scene/);
 assert.match(bridge,/__NYC_RETRY_WEBGL2__ = true/);
 assert.match(main,/window\.location\.hash === '#nyc-webgl2'/);
 assert.match(css,/body\.ios26-game\.touch-enabled:not\(\.native-game-ui\) \.hud-top-left/);
 assert.match(css,/min-width: 780px/);
 assert.match(css,/max-height: 430px/);
 assert.match(css,/env\(safe-area-inset-left\)/);
 assert.match(css,/env\(safe-area-inset-right\)/);
});

test('iOS 26 first frame uses normal culling and waits for GPU completion before advancing', () => {
 const main = read('Engine/Scene/js/main.js');
 assert.match(main, /if \(isIOS26\) renderer\.setSize\(1, 1\)/);
 assert.match(main, /reportStage\('ios26-visible-pipeline-precompile'\);[\s\S]*?await withStartupViewport[\s\S]*?await precompileShaders\(true\)/);
 assert.match(main, /else if \(!useDirectRender\) \{\s*reportStage\('shader-compiling'\);\s*await precompileShaders\(\);/);
 const loop = main.slice(main.indexOf('renderer.setAnimationLoop((now)'));
 assert.match(loop, /if \(bootFailure \|\| waitingForFirstFrame \|\| v7Frames\?\.closed\) return/);
 assert.match(loop, /if \(isIOS26 \|\| warmedUp\) updateSceneCulling\(cameraSystem.camera.position\)/);
 assert.match(loop, /if \(!warmedUp && !isIOS26\) \{/);
 assert.match(loop, /waitingForFirstFrame = true;[\s\S]*?const submittedViewport = viewportRevision;[\s\S]*?completed.then\(\(\) => \{[\s\S]*?waitingForFirstFrame = false;[\s\S]*?if \(!viewportAvailable \|\| submittedViewport !== viewportRevision\) return;\s*firstFrameReady = true;/);
 assert.match(loop, /nativeGameHost\?\.ready[\s\S]*?\.catch\(error => \{\s*showBootFailure\(error\);/);
});

test('native startup recovers WebKit and WebGPU failures once and ignores stale navigation callbacks', () => {
 const bridge = read('Apps/NYC-iOS/NYCGameBridge.swift');
 const web = read('Apps/NYC-iOS/NYCWebView.swift');
 assert.match(web, /webViewWebContentProcessDidTerminate[\s\S]*?bridge\.webContentProcessTerminated\(\)/);
 assert.match(bridge, /guard !reachedReady, !forcedWebGL2, ProcessInfo\.processInfo\.operatingSystemVersion\.majorVersion >= 26/);
 assert.match(bridge, /startupRecoveryReason = reason\s*reloadCity\(cityURL, in: webView, direct: false\)/);
 assert.match(bridge, /if isWebGPUStartupStage, recoverStartupWithWebGL2/);
 assert.match(bridge, /if self.isWebGPUStartupStage,\s*self.recoverStartupWithWebGL2/);
 assert.match(bridge, /func navigationStarted\(\) \{[\s\S]*?startNavigationWatchdog\(\)/);
 assert.match(web, /navigation === activeNavigation/);
 assert.match(bridge, /if !forcedWebGL2 \{\s*forcedWebGL2 = true\s*scripts\.addUserScript\(WKUserScript\(source: "window\.__NYC_RETRY_WEBGL2__ = true;",\s*injectionTime: \.atDocumentStart/);
 assert.match(bridge, /webView\?\.loadFileURL\(url, allowingReadAccessTo: url\.deletingLastPathComponent\(\)\)/);
});
