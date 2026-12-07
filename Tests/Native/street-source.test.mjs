import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {patchNativeStreet} from '../../Tools/WorldCompiler/street-source.mjs';
test('real street source transformation parses before expensive browser capture',()=>{
 const src=readFileSync(new URL('../../Engine/Scene/js/street-details.js',import.meta.url),'utf8');
 const patched=patchNativeStreet(src);
 const syntax=spawnSync(process.execPath,['--input-type=module','--check'],{input:patched,encoding:'utf8'});
 assert.equal(syntax.status,0,syntax.stderr);
 assert.equal((patched.match(/nativeSignalJunctions=/g)||[]).length,2);
 assert.equal((patched.match(/rememberPole\(\{ x:/g)||[]).length,4);
 assert.ok(patched.includes('ALL_AVENUES.filter')&&patched.includes('source.runs.find')&&patched.includes('isOnCurbIsland(px, pz, 0.55)'));
 assert.ok(!patched.includes('b.cz < detailZMin'));
 assert.throws(()=>patchNativeStreet(src.replace('  const placedPoles = [];','  const movedPoles = [];')),/anchor/);
});
