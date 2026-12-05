import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {capturedLandmarkRGB,injectLandmarkSwatches} from '../../Tools/WorldCompiler/landmark-material-capture.mjs';
test('TSL swatches override white material.color without changing geometry',async()=>{
  const source=await readFile('Engine/Scene/js/boroughs.js','utf8');
  const hooked=injectLandmarkSwatches(source);
  assert.equal((hooked.match(/userData\.nativeBaseSRGB/g)||[]).length,3);
  assert.equal(capturedLandmarkRGB({color:{getHex:()=>0xffffff},userData:{nativeBaseSRGB:[.42,.62,.55]}}),0x6b9e8c);
  assert.equal(capturedLandmarkRGB({color:{getHex:()=>0xffffff},userData:{nativeBaseSRGB:[.62,.58,.51]}}),0x9e9482);
  assert.equal(capturedLandmarkRGB({color:{getHex:()=>0xd9a54a}}),0xd9a54a);
  assert.throws(()=>capturedLandmarkRGB({userData:{nativeBaseSRGB:[1,2,3]}}));
});
