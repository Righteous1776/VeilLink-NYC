import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {patchThreePMREM} from '../Scripts/patch-three-pmrem.mjs';
const read=p=>fs.readFileSync(p,'utf8');
test('cooperative PMREM adds async path, retains original GGX and mip algorithm', () => {
 const html=read('Build/City/index.html');
 assert.match(html,/async fromSceneCooperative/);
 assert.match(html,/async _applyPMREMCooperative/);
 assert.match(html,/await this\._renderCubeCooperative\(pmremTarget, lod, this\._ggxMaterial, checkpoint\)/);
 assert.match(html,/this\._renderCube\(pmremTarget, lod, this\._ggxMaterial\)/);
 assert.match(html,/var GGX_SAMPLES = 256/);
 assert.match(html,/var MIN_SIZE = 256/);
 const scripts=[...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
 for(const s of scripts) new vm.Script(s[1]);
 assert.throws(()=>patchThreePMREM('wrong revision'),/anchor/);
});
test('cooperative startup restores sky and refuses lost contexts',()=>{
 const main=read('Engine/Scene/js/main.js'),light=read('Engine/Scene/js/lighting.js');
 assert.match(main,/gl\.fenceSync\(gl\.SYNC_GPU_COMMANDS_COMPLETE,0\)/);
 assert.match(main,/gl\.clientWaitSync\(fence,0,0\)/);
 assert.match(main,/finally \{ gl\.deleteSync\(fence\); \}/);
 assert.match(light,/finally \{\s*this\.sky\.showSunDisc\.value = 1;/);
 assert.match(main,/lighting-pmrem-complete/);
});
test('CI never passes normal gameplay smoke without scene-ready',()=>{
 assert.match(read('Scripts/verify-black-box-export.py'),/assert any\([^\n]*"scene-ready"[^\n]*normal game never reached scene-ready/);
});
