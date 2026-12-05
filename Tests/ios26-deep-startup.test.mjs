import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const read=p=>fs.readFileSync(p,'utf8');
test('original HTML HUD still acknowledges the first frame to the native watchdog',()=>{
 const contract=read('Engine/Scene/js/native-game-contract.js');
 const main=read('Engine/Scene/js/main.js');
 const bridge=read('Apps/NYC-iOS/NYCGameBridge.swift');
 assert.match(contract,/if \(!host\.__NYC_NATIVE_GAME_UI__\) return null/);
 const legacy=main.slice(main.indexOf('if (!firstFrameReady) {',main.indexOf('    // OMEGA:')));
 assert.ok(legacy.indexOf("reportStage('scene-ready')")>legacy.indexOf('firstFrameReady = true') && legacy.indexOf('firstFrameReady = true')>=0);
 assert.match(bridge,/if stage == "scene-ready" \{ ready = true; reachedReady = true; startRuntimeSupervisor\(\) \}/);
});
test('backend tracking survives generic startup stages and does not retry an existing WebGL2 attempt',()=>{
 const b=read('Apps/NYC-iOS/NYCGameBridge.swift');
 assert.match(b,/startupBackend = \.webGPU/);
 assert.match(b,/startupBackend = \.webGL2/);
 assert.match(b,/return startupBackend == \.webGPU/);
 assert.match(b,/startupBackend != \.webGL2, recoverStartupWithWebGL2/);
 assert.match(b,/applicationState == \.active/);
});
test('first-frame submission is not acknowledged without a WebGPU completion API',()=>{
 const m=read('Engine/Scene/js/main.js');
 assert.match(m,/renderer\.backend\.isWebGPUBackend && typeof queue\?\.onSubmittedWorkDone !== 'function'/);
 assert.ok(m.indexOf("reportStage('first-frame-simulation')")<m.indexOf('gamepadControls.update(dt)'));
 assert.match(m,/reportStage\('city-blocks-building'\)/);
 assert.match(m,/reportStage\('webgpu-instance-attributes'\)/);
});
test('native error copy includes bounded stage history',()=>{
 const b=read('Apps/NYC-iOS/NYCGameBridge.swift');
 const s=read('Apps/NYC-iOS/NYCGameScreen.swift');
 assert.match(b,/stageHistory.count > 48/);
 assert.match(s,/bridge\.diagnosticTrace/);
 assert.match(s,/UIApplication\.didReceiveMemoryWarningNotification/);
});

test('iOS26 schedules environment completion before world construction without changing effects',()=>{
 const m=read('Engine/Scene/js/main.js');
 const lighting=read('Engine/Scene/js/lighting.js');
 assert.ok(m.indexOf('await lightingQueue.onSubmittedWorkDone()')<m.indexOf('const cityGrid = buildCityGrid(scene)'));
 assert.match(m,/if \(isIOS26 && renderer\.backend\.isWebGPUBackend\) \{/);
 assert.equal((m.match(/await yieldStartup\(\)/g)||[]).length,5);
 assert.match(m,/scenePass\.setMRT\(sceneMRT\)/);
 assert.match(m,/const ssrPass = ssr\(/);
 assert.match(lighting,/this\.sunLight\.shadow\.mapSize\.set\(tile, tile\)/);
});
