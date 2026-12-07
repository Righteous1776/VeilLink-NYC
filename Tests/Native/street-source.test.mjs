import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {patchNativeStreet} from '../../Tools/WorldCompiler/street-source.mjs';
import {buildSignalAdmission} from '../../Tools/WorldCompiler/signal-admission.mjs';
test('real street source transformation parses before expensive browser capture',()=>{
 const src=readFileSync(new URL('../../Engine/Scene/js/street-details.js',import.meta.url),'utf8');
 const patched=patchNativeStreet(src);
 const syntax=spawnSync(process.execPath,['--input-type=module','--check'],{input:patched,encoding:'utf8'});
 assert.equal(syntax.status,0,syntax.stderr);
 assert.equal((patched.match(/nativeSignalJunctions=/g)||[]).length,2);
 assert.equal((patched.match(/rememberPole\(\{ x:/g)||[]).length,4);
 assert.ok(patched.includes('ALL_AVENUES.filter')&&patched.includes('source.runs.find')&&patched.includes('isOnCurbIsland(px, pz, 0.55)'));
 assert.ok(!patched.includes('b.cz < detailZMin'));
 assert.ok(patched.includes('castShadow = true, nativeName = ""'));
 assert.ok(patched.includes('subwayRailMatrices, true, "V14-Subway-Entrance"'));
 assert.ok(patched.includes('subwayPostMatrices, true, "V14-Subway-Post"'));
 assert.ok(patched.includes('subwayGlobeMatrices, false, "V14-Subway-Globe"'));
 assert.ok(!patched.includes('matrices===subwayRailMatrices'));
 assert.ok(patched.includes('if(nativeName)inst.name=nativeName;'));
 assert.throws(()=>patchNativeStreet(src.replace('  const placedPoles = [];','  const movedPoles = [];')),/anchor/);
});

test('only linked perpendicular controlled approaches admit a fixture',()=>{
 const lanes=[{x:-40,z:0,dx:1,dz:0,length:30},{x:0,z:-40,dx:0,dz:1,length:30},{x:100,z:0,dx:1,dz:0,length:30}];
 assert.equal(buildSignalAdmission(lanes,[{from:0},{from:1},{from:2}])(0,0),true);
 assert.equal(buildSignalAdmission(lanes,[{from:0},{from:2}])(0,0),false);
 assert.equal(buildSignalAdmission(lanes,[{from:0},{from:1},{from:2}])(130,0),false);
 assert.equal(buildSignalAdmission(lanes,[{from:0},{from:1}])(999,0),false);
});
