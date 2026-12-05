import test from 'node:test';import assert from 'node:assert/strict';import fs from 'node:fs';
const read=p=>fs.readFileSync(p,'utf8');
test('V7 explicitly flagged RC and debug paths are exclusive; ordinary release stays legacy',()=>{
 const app=read('Apps/NYC-iOS/VeilLinkNYCApp.swift');
 assert.match(app,/#if NYC_V7_PREVIEW[\s\S]*#available\(iOS 26\.0, \*\)[\s\S]*NYCV7DebugScreen\(\)[\s\S]*#elseif DEBUG[\s\S]*--nyc-v7-webgl2-integration[\s\S]*NYCV7DebugScreen\(\)[\s\S]*else[\s\S]*NYCGameScreen\(\)[\s\S]*#else[\s\S]*NYCGameScreen\(\)/);
 const host=read('Apps/NYC-iOS/Runtime/NYCV7DebugScreen.swift');
 assert.match(host,/message\.webView === current\?\.webView/);
 assert.match(host,/a\.isOutstanding\(r\)/);
 assert.match(host,/read-v2/);assert.match(host,/NYCV7Debug/);
});
test('live renderer proof happens after draw and only V2 writes in V7',()=>{
 const m=read('Engine/Scene/js/main.js');
 assert.match(m,/if\(v7Scope\)return; \/\/ V2 native actor is the sole writer/);
 assert.match(m,/if\(v7Scope\)\{forceWebGL2=true;requestedDirectRender=false;\}/);
 assert.match(m,/await stageV7OriginalFrame\([\s\S]*?v7Frames\.finish\(v7Work,\(\)=>drainGPU\('v7-staged-frame'\)/);
 assert.match(m,/v7Clock\.advance\(now,/);
});

test('V7 maintenance must report completed units and require new proof',()=>{
 const m=read('Engine/Scene/js/main.js'), h=read('Apps/NYC-iOS/Runtime/NYCV7DebugScreen.swift');
 assert.match(m,/reportStage\('v7-maintenance-begin',\{units:runtimeMaintenanceUnits\}\)/);
 assert.match(m,/reportStage\('v7-maintenance-complete',\{units:runtimeMaintenanceUnits\}\)/);
 assert.match(h,/guard maintenance\.complete\(ticket,activeNow:clock\.elapsed\)/);
 assert.match(h,/a\.maintenanceComplete\(\);lastProof/);
});

test('V7 offline injection preserves standalone original module graph and includes actual implementations',()=>{
 const m=read('Engine/Scene/js/main.js'),b=read('Scripts/build-offline.mjs'),html=read('Build/City/index.html');
 assert.doesNotMatch(m,/from ['"]\.\.\/\.\.\/\.\.\/Runtime\//);
 assert.match(b,/inject:\[path\.join\(root,'Runtime','v7-offline-inject\.mjs'\)\]/);
 assert.match(html,/var V7LiveFrames = class/);
 assert.match(html,/var FixedSimulationClock = class/);
});

test('live simulation anchors only to admitted animation timestamps',()=>{
 const m=read('Engine/Scene/js/main.js');
 assert.doesNotMatch(m,/v7Clock\.setActive\(true,lastTime\)/);
 assert.match(m,/if\(!v7Clock\.active\)v7Clock\.setActive\(true,now\);v7Clock\.advance\(now/);
 assert.match(m,/lightingGate\?\.busy[\s\S]*?v7Clock\?\.setActive\(false,now\)/);
});

test('V7 only asks for startup proof after first actual GPU fence and idles between locked probes',()=>{
 const m=read('Engine/Scene/js/main.js'),h=read('Apps/NYC-iOS/Runtime/NYCV7DebugScreen.swift');
 assert.match(m,/result\.status==='completed'&&!firstFrameReady[\s\S]*?reportStage\('v7-first-gpu-completed'\)/);
 assert.match(m,/if\(v7Frames&&firstFrameReady&&!v7Input&&!v7Frames\.request\)\{v7Clock\.setActive\(false,now\);return/);
 assert.match(h,/stage=="v7-adapter-ready",a\.state == \.booting \{adapterReady=true\}/);
 assert.match(h,/stage=="v7-first-gpu-completed"[\s\S]*?validateViewport\(ready:true\)/);
 assert.match(h,/e\.failureReason=firstError/);
});

test('V7 startup avoids speculative empty pipeline, retires suspended host and submits full MRT before postFX',()=>{
 const m=read('Engine/Scene/js/main.js'),h=read('Apps/NYC-iOS/Runtime/NYCV7DebugScreen.swift');
 assert.match(m,/if\(v7Scope\)\{[\s\S]*?reportStage\('v7-staged-startup'\);[\s\S]*?\}else if \(forceWebGL2 && !useDirectRender\)/);
 assert.match(m,/await stageV7OriginalFrame\(/);
 assert.match(m,/assertBootCurrent\(\)/);
 assert.match(h,/active && authority\?\.hostID != nil && authority\?\.state != \.suspended/);
});

test('V7 prepares full real scene shader state without empty postFX and requires captured original sun node',()=>{
 const m=read('Engine/Scene/js/main.js'),b=read('Build/City/index.html');
 assert.match(m,/if \(sceneOnly\) \{[\s\S]*?scenePass\.setup\(\{renderer\}\);[\s\S]*?scenePass\.setSize\(size\.x,size\.y\);[\s\S]*?\} else \{/);
 assert.match(m,/await precompileShaders\(true,true\)/);
 assert.match(m,/sunShadowNode:v7SunShadowNode/);
 assert.match(b,/shadow2\.__NYC_V7_CAPTURE__\?\.\(this\)/);
});

test('OMEGA all V7 frames share one staged graph, mutation queue, and real admitted request',()=>{
 const m=read('Engine/Scene/js/main.js');
 assert.match(m,/if\(v7Frames\)\{[\s\S]*?v7Frames\.begin\([\s\S]*?shadowBatchSize:v7ShadowPrimed\?0:64/);
 assert.doesNotMatch(m,/if\(v7Frames&&!v7Input\)\{\s*try\{\s*v7Work/);
 assert.match(m,/v7Intents\.flush\(/);assert.match(m,/v7Frames\.frameRequest===v7Frames\.request/);
 assert.match(m,/v7Clock\.stepProof\(now,stepSimulation\)/);assert.match(m,/v7Telemetry\.finish\(\)/);
});
