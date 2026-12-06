import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {injectManhattanDetail} from '../../Tools/WorldCompiler/landmark-detail.mjs';
import {injectManhattanAudit} from '../../Tools/WorldCompiler/landmark-audit.mjs';
import {injectManhattanRestoration} from '../../Tools/WorldCompiler/landmark-restoration.mjs';
const source=readFileSync(new URL('../../Engine/Scene/js/landmarks.js',import.meta.url),'utf8');
test('named model details retain site fitting and pass the existing audit/restoration transforms',()=>{
 const detailed=injectManhattanDetail(source);
 assert.ok(detailed.length>source.length);
 const fitCalls=s=>s.split('\n').filter(l=>l.includes('fitToSite(['));
 assert.deepEqual(fitCalls(detailed),fitCalls(source));
 assert.ok(detailed.includes('lionForm(.83,.36,.42,-.27,-.10,0,24)'));
 assert.ok(!detailed.includes('const lion = new THREE.Mesh(new THREE.BoxGeometry(2.6, 1.4, 1.2)'));
 const combined=injectManhattanRestoration(injectManhattanAudit(detailed));
 for(const id of ['empire-state','chrysler','grand-central-metlife','bryant-park-library','one-world-trade']){
   assert.ok(combined.includes('nativeLandmarkScope='+JSON.stringify(id)));
 }
 assert.ok(combined.includes('detailY+=h'));
 assert.ok(combined.includes('nativeSourceAudit'));
});
test('changed or missing source anchor fails closed',()=>{
 assert.throws(()=>injectManhattanDetail(source.replace("site('Empire State Building'), c0, { height: 443 }","site('Empire State Building'), c0, { height: 444 }")),/V13 detail anchor/);
});
