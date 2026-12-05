import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {injectLibertyHD,verifyLibertyEnhancement} from '../../Tools/WorldCompiler/liberty-hd.mjs';
test('original model retained, HD sculpture hook is syntactically valid and scoped',async()=>{
 const original=await readFile('Engine/Scene/js/boroughs.js','utf8');
 const result=injectLibertyHD(original);
 const start=original.indexOf('function buildStatueOfLiberty(parts, mats) {'),end=original.indexOf('// Ellis Island:',start);
 assert.ok(result.includes(original.slice(start,end)));
 const injected=result.slice(result.indexOf('function nativeBuildLibertyHD'),result.indexOf('// Ellis Island:'));
 assert.doesNotThrow(()=>new Function(injected));
 for(const needle of ['LatheGeometry(dense,64)','SphereGeometry(1.7, 48, 32)','nativeMeasureLiberty','TorusGeometry','CapsuleGeometry'])assert.ok(injected.includes(needle));
 assert.equal(result.split('nativeCaptureLiberty(parts, lm);').length,2);
});
test('detail budget, original envelope and actual compiled ownership gates',()=>{
 const baseline={triangles:2000,parts:50,min:[0,0,0],max:[50,90,50]};
 const enhanced={...baseline,triangles:10000,parts:60};
 const report={schema:'nyc-liberty-enhancement.v1',method:'procedural-original-extension',baseline,enhanced};
 const index={landmarkCoverage:{source:{'statue-of-liberty':{sourceTriangles:10000,fragments:11000}}}};
 const coverage={'statue-of-liberty':{min:[0,0,0],max:[50,90,50],fragments:11000,normalVertices:33000}};
 assert.equal(verifyLibertyEnhancement(report,index,coverage).ratio,5);
 assert.throws(()=>verifyLibertyEnhancement({...report,enhanced:{...enhanced,max:[51,90,50]}},index,coverage));
 assert.throws(()=>verifyLibertyEnhancement({...report,enhanced:{...enhanced,triangles:20000}},index,coverage));
 assert.throws(()=>verifyLibertyEnhancement(report,index,{'statue-of-liberty':{...coverage['statue-of-liberty'],normalVertices:1}}));
});
