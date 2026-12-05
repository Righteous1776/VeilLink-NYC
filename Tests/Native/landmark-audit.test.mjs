import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {addGeometryAudit,injectManhattanAudit,injectBoroughAudit,manhattanScopes,boroughScopes,attachLandmarkAudit,verifyLandmarkAudit} from '../../Tools/WorldCompiler/landmark-audit.mjs';
test('all source instrumentation anchors exist exactly once',async()=>{
 const m=injectManhattanAudit(await readFile('Engine/Scene/js/landmarks.js','utf8'));
 const b=injectBoroughAudit(await readFile('Engine/Scene/js/boroughs.js','utf8'));
 for(const id of Object.values(manhattanScopes))assert.ok(m.includes('nativeLandmarkScope='+JSON.stringify(id)));
 for(const id of boroughScopes)assert.ok(b.includes('nativeAuditScope='+JSON.stringify(id)));
 assert.ok(b.includes('nativeAuditScope=spec.id'));
});
test('counts actual source attributes and catches missing or tampered scope evidence',()=>{
 const geometry={attributes:{position:{count:6},normal:{},uv:{}}},material={type:'Test',color:{getHex:()=>0xffffff},colorNode:{},roughness:.7};
 const sourceScopes={},emittedScopes={};
 for(const id of Object.values(manhattanScopes))addGeometryAudit(sourceScopes,id,geometry,material);
 addGeometryAudit(emittedScopes,'landmark',geometry,material,3);
 addGeometryAudit(emittedScopes,'ground',geometry,{color:{getHex:()=>0x123456}},2);
 assert.equal(emittedScopes.landmark.triangles,6);
 assert.equal(emittedScopes.landmark.unresolvedNodeColorTriangles,6);
 assert.equal(emittedScopes.landmark.normalTriangles,6);
 const index={sourceCount:10,counts:{landmark:6,ground:4},degenerate:0};
 attachLandmarkAudit(index,{sourceScopes,emittedScopes},'static');
 assert.equal(verifyLandmarkAudit(index,'static').pack,'static');
 delete index.landmarkAudit.sourceScopes['empire-state'];
 assert.throws(()=>verifyLandmarkAudit(index,'static'),/missing source landmark/);
});
