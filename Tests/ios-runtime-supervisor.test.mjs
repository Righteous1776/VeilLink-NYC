import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const m=fs.readFileSync('Engine/Scene/js/main.js','utf8'),b=fs.readFileSync('Apps/NYC-iOS/NYCGameBridge.swift','utf8'),w=fs.readFileSync('Apps/NYC-iOS/NYCWebView.swift','utf8');
test('runtime monitor starts at scene-ready and observes actual completion counters',()=>{
 assert.match(b,/if stage == "scene-ready" \{ ready = true; reachedReady = true; startRuntimeSupervisor\(\)/);
 assert.match(m,/frameGovernor\.completed : runtimeSubmittedFrames/);
 assert.match(m,/runtimeMaintenanceUnits\+\+/);
 assert.match(b,/runtimeHealth\.accepts\(token: token\)/);
});
test('post-ready failures stay distinct and same-quality restart is explicit',()=>{
 assert.match(b,/reachedReady \? "runtime-failure" : "startup-failure"/);
 assert.match(b,/window\.__NYC_RUNTIME_STOP__/);
 assert.match(b,/func restartCurrentRenderer\(\)/);
 assert.match(m,/renderer\.setAnimationLoop\(null\);frameGovernor\?\.close\(\);lightingGate\?\.close\(\)/);
});
test('native checkpoint is private, fixed request and monotonic restore',()=>{
 assert.match(w,/message\.name == "nycCheckpoint"/);
 assert.match(w,/packet\["kind"\] as\? String == "read"/);
 assert.match(m,/nativeSaved\.savedAt > \(saved\?\.savedAt \|\| 0\)/);
 assert.match(b,/NYCCheckpointStore\.standard\.save\(checkpoint\)/);
});
test('runtime watchdog does not depend on cumulative console quota',()=>{
 assert.doesNotMatch(w,/count > 2000/);
 assert.match(w,/now - windowStart >= 10000/);
 assert.match(b,/JSON\.stringify\(window\.__NYC_RUNTIME_HEALTH__/);
});
